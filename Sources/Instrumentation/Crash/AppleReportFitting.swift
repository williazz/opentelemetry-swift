/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if CrashReporting

import Foundation

/// Fits an Apple-format crash report into `maxStackTraceBytes` without losing what a backend needs
/// to symbolicate it.
///
/// A full report is mostly its `Binary Images` list, several hundred KB on iOS, and that list is
/// at the end, so cutting the text from the end drops the load addresses and UUIDs of the images
/// the stacks point into. A report over the limit is therefore rebuilt, keeping in order:
///
/// 1. only the binary images that a kept stack frame points into, as Apple's own reports do
/// 2. every thread, then without the last threads that did not crash, until the report fits
/// 3. the first and last frames of each remaining backtrace, dropping frames from the middle of
///    the longest, as a stack overflow's thousand-frame crashed thread needs
///
/// The header, the crashed thread, the last exception backtrace and the crashed thread's
/// registers are always kept. The sections after the image list (KSCrash's extra information) are
/// dropped. A report that still does not fit is cut from the end. A report within the limit is
/// returned unchanged.
enum AppleReportFitting {
  private static let imagesHeading = "Binary Images:"

  static func fit(_ report: String, maxBytes: Int) -> String {
    guard report.utf8.count > maxBytes else {
      return report
    }
    let lines = report.components(separatedBy: "\n")
    guard let imagesStart = lines.firstIndex(of: imagesHeading) else {
      return UTF8Truncation.truncate(report, maxBytes: maxBytes)
    }
    let imagesEnd = lines[(imagesStart + 1)...].firstIndex { $0.trimmingCharacters(in: .whitespaces).isEmpty } ?? lines.count
    let images = lines[(imagesStart + 1) ..< imagesEnd].compactMap(BinaryImageLine.init)

    var sections = Section.split(Array(lines[..<imagesStart]))
    for index in sections.indices {
      sections[index].images = imageIndices(sections[index], images: images)
    }
    while byteCount(sections, images: images) > maxBytes,
          let last = sections.lastIndex(where: \.isDroppableThread) {
      sections.remove(at: last)
      if last > 0, sections[last - 1].isBlank {
        sections.remove(at: last - 1)
      }
    }
    while byteCount(sections, images: images) > maxBytes,
          let longest = sections.indices.max(by: { sections[$0].frameCount < sections[$1].frameCount }),
          sections[longest].frameCount > 2 {
      sections[longest].dropMiddleFrames(bytes: byteCount(sections, images: images) - maxBytes)
      sections[longest].images = imageIndices(sections[longest], images: images)
    }
    return UTF8Truncation.truncate(assemble(sections, images: images), maxBytes: maxBytes)
  }

  private static func imageIndices(_ section: Section, images: [BinaryImageLine]) -> Set<Int> {
    Set(section.frameAddresses.compactMap { address in
      images.firstIndex { $0.range.contains(address) }
    })
  }

  private static func usedImages(_ sections: [Section]) -> [Int] {
    sections.reduce(into: Set<Int>()) { $0.formUnion($1.images) }.sorted()
  }

  /// The UTF-8 length of `assemble(sections, images:)`, without building it.
  private static func byteCount(_ sections: [Section], images: [BinaryImageLine]) -> Int {
    let body = sections.reduce(0) { total, section in
      section.lines.reduce(total) { $0 + $1.utf8.count + 1 }
    }
    return usedImages(sections).reduce(body + imagesHeading.utf8.count + 1) { $0 + images[$1].text.utf8.count + 1 }
  }

  private static func assemble(_ sections: [Section], images: [BinaryImageLine]) -> String {
    let body = sections.flatMap(\.lines)
    return (body + [imagesHeading] + usedImages(sections).map { images[$0].text }).joined(separator: "\n") + "\n"
  }

  /// A run of lines: a thread's backtrace, which may be dropped unless it crashed, or anything else.
  private struct Section {
    var lines: [String]
    var isDroppableThread = false
    var thread: Int?
    /// Indices of the binary images this section's frames point into.
    var images: Set<Int> = []

    var isBlank: Bool {
      lines.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var frameAddresses: [UInt64] {
      lines.compactMap(Self.frameAddress)
    }

    var frameCount: Int {
      frameAddresses.count
    }

    /// Drops frames from the middle of the backtrace, never its first or last, until at least
    /// `bytes` UTF-8 bytes are gone. The kept frames keep their numbers, so the gap shows.
    mutating func dropMiddleFrames(bytes: Int) {
      var frames = lines.indices.filter { Self.frameAddress(lines[$0]) != nil }
      var dropped = Set<Int>()
      var droppedBytes = 0
      while droppedBytes < bytes, frames.count > 2 {
        let index = frames.remove(at: frames.count / 2)
        dropped.insert(index)
        droppedBytes += lines[index].utf8.count + 1
      }
      lines = lines.indices.filter { !dropped.contains($0) }.map { lines[$0] }
    }

    /// The instruction address of a backtrace line, `3   Module   0x000000010253fc54 ...`, which
    /// every report style writes.
    private static func frameAddress(_ line: String) -> UInt64? {
      let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
      guard fields.count >= 3, Int(fields[0]) != nil,
            let address = fields.dropFirst(2).first(where: { $0.hasPrefix("0x") }) else {
        return nil
      }
      return UInt64(address.dropFirst(2), radix: 16)
    }

    /// Splits the text before the image list at each thread's backtrace. A backtrace starts at
    /// `Thread N name:` or `Thread N:` and ends at the next blank line.
    static func split(_ lines: [String]) -> [Section] {
      var sections: [Section] = []
      var current = Section(lines: [])
      for line in lines {
        if let thread = threadHeading(line), current.thread != thread {
          if !current.lines.isEmpty {
            sections.append(current)
          }
          current = Section(lines: [], isDroppableThread: true, thread: thread)
        } else if line.trimmingCharacters(in: .whitespaces).isEmpty, current.thread != nil {
          sections.append(current)
          current = Section(lines: [])
        }
        current.lines.append(line)
        if line.hasSuffix(" Crashed:") {
          current.isDroppableThread = false
        }
      }
      if !current.lines.isEmpty {
        sections.append(current)
      }
      return sections
    }

    /// The thread number of `Thread 3:`, `Thread 3 Crashed:` or `Thread 3 name:  ...`; not of
    /// `Thread 3 crashed with ARM-64 Thread State:`, which starts the register dump.
    private static func threadHeading(_ line: String) -> Int? {
      guard line.hasPrefix("Thread ") else {
        return nil
      }
      let rest = line.dropFirst("Thread ".count)
      let digits = rest.prefix(while: \.isNumber)
      let tail = rest.dropFirst(digits.count)
      guard let number = Int(digits),
            tail == ":" || tail == " Crashed:" || tail.hasPrefix(" name:") else {
        return nil
      }
      return number
    }
  }

  /// `0x10251c000 - 0x102b3bfff HackerNewsDemo arm64  <84cddc91...> /path/HackerNewsDemo`
  private struct BinaryImageLine {
    let text: String
    let range: ClosedRange<UInt64>

    init?(_ text: String) {
      let fields = text.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
      guard fields.count >= 3, fields[1] == "-",
            let start = UInt64(fields[0].dropFirst(2), radix: 16),
            let end = UInt64(fields[2].dropFirst(2), radix: 16), start <= end else {
        return nil
      }
      self.text = text
      range = start ... end
    }
  }
}

#endif
