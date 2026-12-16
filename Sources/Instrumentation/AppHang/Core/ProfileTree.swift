/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// The main thread's stack samples over one window, merged into a call tree.
///
/// Each sample is a path from the outermost frame to the innermost, and samples that share their
/// outer frames share those nodes, so a minute of samples costs as many nodes as it has distinct
/// call paths. The tree holds at most `maxNodes`: a sample whose path would need more is counted
/// at the deepest node it already has, so no sample is lost, only the detail below that node.
struct ProfileTree {
  struct Node {
    let address: UInt
    let parent: Int
    var children: [UInt: Int] = [:]
    /// Samples whose innermost recorded frame is this node, with the main thread on a CPU.
    var running = 0
    /// The same, with the main thread waiting: blocked on a lock, a semaphore or I/O.
    var blocked = 0
  }

  /// The image a frame falls in, and where in it.
  struct Frame: Equatable {
    /// Index into the images the encoding lists.
    let image: Int
    /// From the image's load address.
    let offset: UInt
  }

  /// A profile written out for a log record.
  struct Encoded: Equatable {
    /// One line per node, `<parent> <frame> <running> <blocked>`, parents before children. Line 0
    /// is the root, `-1 - <running> <blocked>`, which holds samples no emitted frame could take.
    /// `<frame>` is `<image index>+0x<offset>`, or `?+0x<address>` outside every known image.
    let nodes: String
    /// One line per image a node falls in, `<name> <uuid>`, in index order.
    let images: String
    /// Whether some nodes were left out, to fit the node limit or the byte budget, and their
    /// samples counted at their nearest emitted ancestor.
    let isTruncated: Bool
  }

  let maxNodes: Int
  private(set) var nodes: [Node] = [Node(address: 0, parent: -1)]
  private(set) var runningCount = 0
  private(set) var blockedCount = 0
  private(set) var hitNodeLimit = false

  init(maxNodes: Int) {
    self.maxNodes = max(maxNodes, 1)
  }

  var sampleCount: Int { runningCount + blockedCount }

  /// Adds one sample. `addresses` are innermost first, as a backtrace lists them.
  mutating func add(addresses: [UInt], isRunning: Bool) {
    var index = 0
    for address in addresses.reversed() {
      if let child = nodes[index].children[address] {
        index = child
        continue
      }
      guard nodes.count < maxNodes else {
        hitNodeLimit = true
        break
      }
      nodes.append(Node(address: address, parent: index))
      nodes[index].children[address] = nodes.count - 1
      index = nodes.count - 1
    }
    if isRunning {
      nodes[index].running += 1
      runningCount += 1
    } else {
      nodes[index].blocked += 1
      blockedCount += 1
    }
  }

  /// Writes the tree out within `byteBudget` bytes of node lines. Nodes are chosen heaviest
  /// subtree first, so what fits is the part of the profile that explains the most samples; a
  /// node left out gives its samples to its nearest chosen ancestor. `resolve` maps addresses to
  /// the images they fall in, and lists those images.
  func encoded(byteBudget: Int, resolve: ([UInt]) -> (frames: [UInt: Frame], images: [String])) -> Encoded {
    var subtree = nodes.map { $0.running + $0.blocked }
    for index in stride(from: nodes.count - 1, to: 0, by: -1) {
      subtree[nodes[index].parent] += subtree[index]
    }
    let order = (1 ..< max(nodes.count, 1)).sorted {
      subtree[$0] != subtree[$1] ? subtree[$0] > subtree[$1] : $0 < $1
    }
    let resolved = resolve(Array(Set(nodes.dropFirst().map(\.address))))

    var outputIndex = [Int](repeating: -1, count: nodes.count)
    outputIndex[0] = 0
    var chosen: [(node: Int, parent: Int, frame: Frame?)] = [(0, -1, nil)]
    var bytes = 0
    var isTruncated = hitNodeLimit
    for index in order {
      let node = nodes[index]
      let parent = outputIndex[node.parent]
      guard parent >= 0, subtree[index] > 0 else {
        isTruncated = isTruncated || subtree[index] > 0
        continue
      }
      let frame = resolved.frames[node.address]
      // The counts are appended later; budget for them as at most six digits each.
      let length = "\(parent) \(Self.text(frame, address: node.address))".utf8.count + 15
      guard bytes + length <= byteBudget else {
        isTruncated = true
        continue
      }
      bytes += length
      outputIndex[index] = chosen.count
      chosen.append((index, parent, frame))
    }

    var running = [Int](repeating: 0, count: chosen.count)
    var blocked = [Int](repeating: 0, count: chosen.count)
    var target = [Int](repeating: 0, count: nodes.count)
    for index in 0 ..< nodes.count {
      target[index] = outputIndex[index] >= 0 ? outputIndex[index] : target[nodes[index].parent]
      running[target[index]] += nodes[index].running
      blocked[target[index]] += nodes[index].blocked
    }

    // Only the images an emitted node falls in are listed, renumbered in order of first use.
    var imageIndex: [Int: Int] = [:]
    var images: [String] = []
    var lines: [String] = []
    for (position, entry) in chosen.enumerated() {
      var frameText = "-"
      if position > 0 {
        var frame = entry.frame
        if let original = frame {
          let index = imageIndex[original.image] ?? images.count
          if index == images.count {
            imageIndex[original.image] = index
            images.append(resolved.images[original.image])
          }
          frame = Frame(image: index, offset: original.offset)
        }
        frameText = Self.text(frame, address: nodes[entry.node].address)
      }
      lines.append("\(entry.parent) \(frameText) \(running[position]) \(blocked[position])")
    }
    return Encoded(nodes: lines.joined(separator: "\n"), images: images.joined(separator: "\n"), isTruncated: isTruncated)
  }

  private static func text(_ frame: Frame?, address: UInt) -> String {
    guard let frame else {
      return "?+0x" + String(address, radix: 16)
    }
    return "\(frame.image)+0x" + String(frame.offset, radix: 16)
  }
}
