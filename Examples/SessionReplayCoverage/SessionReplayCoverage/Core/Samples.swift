/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

/// One sampled component on a grid screen: its region id, a small caption under it, and its view.
struct Sample {
  enum Width { case half, full }
  let id: String
  let caption: String
  var width: Width = .half
  var height: CGFloat = 110
  /// Whether the grid marks the returned view as the region. Turn off when `make` marks a subview.
  var marksView = true
  let make: @MainActor () -> UIView
}

/// A UIKit screen of samples in a two-column grid under a title, laid out by frames so the grid
/// itself adds nothing for replay to draw beyond the captions.
final class SampleGridViewController: UIViewController {
  private let heading: String
  private let samples: [Sample]
  private var tiles: [(sample: Sample, view: UIView, caption: UILabel)] = []
  private let titleLabel = UILabel()

  init(_ heading: String, _ samples: [Sample]) {
    self.heading = heading
    self.samples = samples
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    titleLabel.text = heading
    titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
    titleLabel.textColor = .secondaryLabel
    view.addSubview(titleLabel)
    for sample in samples {
      let content = sample.make()
      let caption = UILabel()
      caption.text = sample.caption
      caption.font = .systemFont(ofSize: 11)
      caption.textColor = .secondaryLabel
      caption.adjustsFontSizeToFitWidth = true
      view.addSubview(content)
      view.addSubview(caption)
      if sample.marksView { content.coverage(sample.id) }
      tiles.append((sample, content, caption))
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let inset = view.safeAreaInsets
    let margin: CGFloat = 24, gap: CGFloat = 16
    let width = view.bounds.width - inset.left - inset.right - 2 * margin
    let half = (width - gap) / 2
    titleLabel.frame = CGRect(x: inset.left + margin, y: inset.top + 8, width: width, height: 20)
    var y = inset.top + 40, column = 0
    var rowHeight: CGFloat = 0
    for tile in tiles {
      let full = tile.sample.width == .full
      if full || column == 2 { if column > 0 { y += rowHeight + 26; rowHeight = 0 }; column = 0 }
      let x = inset.left + margin + CGFloat(column) * (half + gap)
      let w = full ? width : half
      tile.view.frame = CGRect(x: x, y: y, width: w, height: tile.sample.height)
      tile.caption.frame = CGRect(x: x, y: y + tile.sample.height + 4, width: w, height: 14)
      rowHeight = max(rowHeight, tile.sample.height)
      column = full ? 2 : column + 1
    }
  }
}

/// One sampled SwiftUI component on a grid screen.
struct SUISample {
  let id: String
  let caption: String
  var full = false
  var height: CGFloat = 110
  /// Whether the grid marks the sample's frame as the region. Turn off when the content marks itself.
  var marksView = true
  let view: AnyView

  init<V: View>(_ id: String, _ caption: String, full: Bool = false, height: CGFloat = 110, marksView: Bool = true,
                @ViewBuilder _ content: () -> V) {
    self.id = id
    self.caption = caption
    self.full = full
    self.height = height
    self.marksView = marksView
    view = AnyView(content())
  }
}

/// The SwiftUI twin of `SampleGridViewController`: a title and a two-column grid of samples.
struct SampleGrid: View {
  let heading: String
  let samples: [SUISample]

  init(_ heading: String, _ samples: [SUISample]) {
    self.heading = heading
    self.samples = samples
  }

  private var rows: [[SUISample]] {
    var rows: [[SUISample]] = []
    for sample in samples {
      if sample.full || rows.last.map({ $0.count == 2 || $0.first!.full }) ?? true { rows.append([sample]) } else { rows[rows.count - 1].append(sample) }
    }
    return rows
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 26) {
      Text(heading).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).frame(height: 20)
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        HStack(alignment: .top, spacing: 16) {
          ForEach(row, id: \.id) { sample in
            VStack(alignment: .leading, spacing: 4) {
              sample.view
                .frame(maxWidth: .infinity, minHeight: sample.height, maxHeight: sample.height)
                .modifier(MarkIf(id: sample.marksView ? sample.id : nil))
              Text(sample.caption).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).frame(height: 14)
            }
          }
          if row.count == 1 && !row[0].full { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 24)
    .padding(.top, 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(uiColor: .systemBackground))
  }
}

private struct MarkIf: ViewModifier {
  let id: String?
  func body(content: Content) -> some View {
    if let id { content.coverage(id) } else { content }
  }
}

/// Hosts a SwiftUI screen in a `UIHostingController`.
@MainActor
func hosting<V: View>(_ view: V) -> UIViewController {
  UIHostingController(rootView: view)
}
