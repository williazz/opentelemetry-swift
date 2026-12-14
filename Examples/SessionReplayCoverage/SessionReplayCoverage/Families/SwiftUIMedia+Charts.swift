/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Charts
import SwiftUI

extension SwiftUIMediaFamily {
  /// Chart3D renders through RealityKit, whose pipeline compilation aborts the app in the iOS 27.2
  /// simulator (MTLSimDriver XPC error), so its screen only exists on devices.
  @MainActor static var chart3DScreens: [CoverageScreen] {
    #if targetEnvironment(simulator)
      []
    #else
      [
        CoverageScreen(id: "swiftui.media.chart-3d", components: ["Chart3D", "SurfacePlot"], hold: 4.5) {
          hosting(SampleGrid("Chart3D", [
              SUISample("Chart3D#surface", "Chart3D SurfacePlot", full: true, height: 230) {
                Chart3D {
                  SurfacePlot(x: "x", y: "y", z: "z") { x, z in sin(x) * cos(z) }
                    .foregroundStyle(.heightBased)
                }
                .chartXScale(domain: -3 ... 3)
                .chartZScale(domain: -3 ... 3)
                .chartYScale(domain: -1.5 ... 1.5)
                .coverage("SurfacePlot#sin-cos")
              },
            ]))
        },
      ]
    #endif
  }

  @MainActor static var chartScreens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.media.chart-marks",
                     components: ["Chart", "BarMark", "LineMark", "AreaMark", "PointMark", "RuleMark", "RectangleMark", "SectorMark"]) {
        hosting(SampleGrid("Chart marks", [
          SUISample("BarMark#grouped", "BarMark by series", height: 150) {
            Chart(SBChartData.sales) { row in
              BarMark(x: .value("Month", row.month), y: .value("Sales", row.value))
                .foregroundStyle(by: .value("Store", row.store))
                .position(by: .value("Store", row.store))
            }
            .coverage("Chart#grouped-bars")
          },
          SUISample("LineMark#symbols", "LineMark catmullRom", height: 150) {
            Chart(SBChartData.sales) { row in
              LineMark(x: .value("Month", row.month), y: .value("Sales", row.value))
                .foregroundStyle(by: .value("Store", row.store))
                .symbol(by: .value("Store", row.store))
                .interpolationMethod(.catmullRom)
            }
          },
          SUISample("AreaMark#stacked", "AreaMark stacked", height: 150) {
            Chart(SBChartData.sales) { row in
              AreaMark(x: .value("Month", row.month), y: .value("Sales", row.value))
                .foregroundStyle(by: .value("Store", row.store))
            }
          },
          SUISample("PointMark#scatter", "PointMark scatter", height: 150) {
            Chart(SBChartData.points) { point in
              PointMark(x: .value("x", point.x), y: .value("y", point.y))
                .foregroundStyle(by: .value("Group", point.group))
                .symbolSize(point.size)
            }
          },
          SUISample("RuleMark#threshold", "RuleMark + annotation", height: 150) {
            Chart {
              ForEach(SBChartData.sales.filter { $0.store == "A" }) { row in
                BarMark(x: .value("Month", row.month), y: .value("Sales", row.value)).foregroundStyle(.gray.opacity(0.5))
              }
              RuleMark(y: .value("Goal", 60))
                .foregroundStyle(.red)
                .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                .annotation(position: .top, alignment: .leading) { Text("Goal 60").font(.caption2).foregroundStyle(.red) }
            }
          },
          SUISample("RectangleMark#heatmap", "RectangleMark heatmap", height: 150) {
            Chart(SBChartData.heat) { cell in
              RectangleMark(x: .value("x", cell.x), y: .value("y", cell.y))
                .foregroundStyle(by: .value("v", cell.value))
            }
            .chartLegend(.hidden)
          },
          SUISample("SectorMark#donut", "SectorMark donut", height: 150) {
            Chart(SBChartData.share) { slice in
              SectorMark(angle: .value("Share", slice.value), innerRadius: .ratio(0.55), angularInset: 2)
                .cornerRadius(4)
                .foregroundStyle(by: .value("Name", slice.name))
            }
          },
          SUISample("BarMark#horizontal-dark", "horizontal on dark", height: 150) {
            Chart(SBChartData.share) { slice in
              BarMark(x: .value("Share", slice.value), y: .value("Name", slice.name))
                .foregroundStyle(.orange.gradient)
                .annotation(position: .trailing) { Text("\(Int(slice.value))%").font(.caption2).foregroundStyle(.white) }
            }
            .padding(8)
            .background(.black)
            .environment(\.colorScheme, .dark)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.media.chart-plots",
                     components: ["Plot", "BarPlot", "LinePlot", "AreaPlot", "PointPlot", "RectanglePlot", "RulePlot", "SectorPlot"]) {
        hosting(SampleGrid("Vectorized plots", [
          SUISample("BarPlot#data", "BarPlot", height: 150) {
            Chart { BarPlot(SBChartData.share, x: .value("Name", \.name), y: .value("Share", \.value)).foregroundStyle(.blue) }
          },
          SUISample("LinePlot#function", "LinePlot function", height: 150) {
            Chart { LinePlot(x: "x", y: "y", domain: -6 ... 6) { sin($0) }.foregroundStyle(.orange) }
          },
          SUISample("AreaPlot#function", "AreaPlot function", height: 150) {
            Chart { AreaPlot(x: "x", y: "y", domain: 0 ... 6) { exp(-$0 / 2) * 10 }.foregroundStyle(.green.opacity(0.5)) }
          },
          SUISample("PointPlot#data", "PointPlot", height: 150) {
            Chart { PointPlot(SBChartData.points, x: .value("x", \.x), y: .value("y", \.y)).foregroundStyle(.purple) }
          },
          SUISample("RectanglePlot#data", "RectanglePlot", height: 150) {
            Chart { RectanglePlot(SBChartData.heat, x: .value("x", \.x), y: .value("y", \.y)).foregroundStyle(.teal.opacity(0.6)) }
          },
          SUISample("RulePlot#data", "RulePlot", height: 150) {
            Chart { RulePlot(SBChartData.points, x: .value("x", \.x), yStart: .value("y0", \.zero), yEnd: .value("y", \.y)).foregroundStyle(.red) }
          },
          SUISample("SectorPlot#pie", "SectorPlot", height: 150) {
            Chart { SectorPlot(SBChartData.share, angle: .value("Share", \.value)).foregroundStyle(by: .value("Name", \.name)) }
          },
          SUISample("Plot#wrapped", "Plot { }", height: 150) {
            Chart {
              Plot {
                ForEach(SBChartData.share) { slice in
                  LineMark(x: .value("Name", slice.name), y: .value("Share", slice.value))
                  PointMark(x: .value("Name", slice.name), y: .value("Share", slice.value))
                }
              }
              .foregroundStyle(.indigo)
            }
          },
        ]))
      },
      CoverageScreen(id: "swiftui.media.chart-config",
                     components: ["ChartAxisContent", "ChartPlotContent", "BasicChartSymbolShape", "AnyChartSymbolShape", "chartLegend",
                                  "annotation"]) {
        hosting(SampleGrid("Axes, legends, symbols", [
          SUISample("ChartAxisContent#custom", "chartXAxis AxisMarks", height: 150) {
            Chart(SBChartData.sales.filter { $0.store == "B" }) { row in
              LineMark(x: .value("Month", row.month), y: .value("Sales", row.value))
            }
            .chartXAxis {
              AxisMarks(values: .automatic) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                AxisTick()
                AxisValueLabel().font(.caption2.bold())
              }
            }
            .chartYAxis { AxisMarks(position: .leading) }
          },
          SUISample("ChartPlotContent#styled", "chartPlotStyle", height: 150) {
            Chart(SBChartData.share) { slice in
              BarMark(x: .value("Name", slice.name), y: .value("Share", slice.value))
            }
            .chartPlotStyle { $0.background(.yellow.opacity(0.2)).border(.orange, width: 2) }
            .chartYAxis(.hidden)
          },
          SUISample("chartLegend#top", "legend top", height: 150) {
            Chart(SBChartData.sales) { row in
              BarMark(x: .value("Month", row.month), y: .value("Sales", row.value)).foregroundStyle(by: .value("Store", row.store))
            }
            .chartLegend(position: .top, alignment: .center)
          },
          SUISample("annotation#bar", "annotations", height: 150) {
            Chart(SBChartData.share) { slice in
              BarMark(x: .value("Name", slice.name), y: .value("Share", slice.value))
                .foregroundStyle(.mint)
                .annotation(position: .top) { Text("\(Int(slice.value))").font(.caption2.bold()) }
            }
          },
          SUISample("BasicChartSymbolShape#all", "symbol shapes", height: 150) {
            Chart {
              ForEach(Array(SBChartData.symbols.enumerated()), id: \.offset) { index, symbol in
                PointMark(x: .value("x", index), y: .value("y", index % 3))
                  .symbol(symbol)
                  .symbolSize(160)
              }
            }
          },
          SUISample("AnyChartSymbolShape#custom", "AnyChartSymbolShape", height: 150) {
            Chart(SBChartData.points) { point in
              PointMark(x: .value("x", point.x), y: .value("y", point.y))
                .symbol(AnyChartSymbolShape(SBChartData.symbols[Int(point.x) % SBChartData.symbols.count]))
                .foregroundStyle(.pink)
            }
          },
        ]))
      },
    ]
  }
}

enum SBChartData {
  struct Sale: Identifiable { let id = UUID(); let month: String; let store: String; let value: Double }
  struct Point: Identifiable { let id = UUID(); let x: Double; let y: Double; let group: String; let size: Double; var zero = 0.0 }
  struct Cell: Identifiable { let id = UUID(); let x: String; let y: String; let value: Double }
  struct Slice: Identifiable { let id = UUID(); let name: String; let value: Double }

  static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun"]
  static let sales: [Sale] = months.enumerated().flatMap { index, month in
    [Sale(month: month, store: "A", value: Double(30 + index * 8)), Sale(month: month, store: "B", value: Double(50 - index * 4 + (index % 2) * 10))]
  }
  static let points: [Point] = (0 ..< 16).map { index in
    let x = Double(index)
    return Point(x: x, y: (x * 7).truncatingRemainder(dividingBy: 11) + 2, group: index % 2 == 0 ? "Even" : "Odd", size: Double(30 + index * 8))
  }
  static let heat: [Cell] = ["Mon", "Tue", "Wed", "Thu"].enumerated().flatMap { yi, y in
    ["9", "12", "15", "18"].enumerated().map { xi, x in Cell(x: x, y: y, value: Double((xi * 3 + yi * 5) % 7)) }
  }
  static let share: [Slice] = [Slice(name: "iOS", value: 46), Slice(name: "Android", value: 38), Slice(name: "Web", value: 12), Slice(name: "Other", value: 4)]
  static let symbols: [BasicChartSymbolShape] = [.circle, .square, .triangle, .diamond, .pentagon, .plus, .cross, .asterisk]
}
