// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import DirlumeCore
import SwiftUI

struct Tile: Identifiable, Sendable {
    /// Entry ID; `-1` for the aggregated "Other items" tile of the current folder.
    var id: Int64
    /// Unique among all tiles, including nested ones.
    var key: String
    /// The top-level entry selected or opened when this tile is clicked; `nil` for "Other" tiles.
    var target: Int64?
    var name: String
    var weight: Int64
    var rect: CGRect
    /// 0 for the current folder's children, 1 for their nested children.
    var depth = 0
    var isOther = false
    /// Has nested tiles drawn inside it.
    var nested = false
}

/// Squarified treemap (Bruls, Huizing, van Wijk) with an optional second level for the largest folders.
/// Tiles below a minimum area are aggregated into an "Other items" tile so no unreadable slivers remain.
enum TreemapLayout {
    static let minimumTileArea: CGFloat = 20 * 20
    static let nestedHeader: CGFloat = 20

    static func layout(
        _ entries: [FileEntry], measure: ByteMeasure, size: CGSize, otherBytes: Int64 = 0,
        children: [Int64: [FileEntry]] = [:]
    ) -> [Tile] {
        let bounds = CGRect(origin: .zero, size: size)
        var tiles = level(
            entries, measure: measure, rect: bounds, otherBytes: otherBytes, depth: 0, parent: nil,
            minimumArea: minimumTileArea)
        for index in tiles.indices {
            let tile = tiles[index]
            guard !tile.isOther, let nestedEntries = children[tile.id], !nestedEntries.isEmpty,
                tile.rect.width >= 90, tile.rect.height >= 60
            else { continue }
            let inner = CGRect(
                x: tile.rect.minX + 4, y: tile.rect.minY + nestedHeader, width: tile.rect.width - 8,
                height: tile.rect.height - nestedHeader - 4)
            let listed = nestedEntries.reduce(Int64(0)) { $0 + max(0, $1.bytes(measure)) }
            let nested = level(
                nestedEntries, measure: measure, rect: inner, otherBytes: max(0, tile.weight - listed), depth: 1,
                parent: tile.id, minimumArea: 10 * 10)
            // A single nested tile adds nothing over its parent.
            guard nested.count > 1 else { continue }
            tiles[index].nested = true
            tiles += nested
        }
        return tiles
    }

    private static func level(
        _ entries: [FileEntry], measure: ByteMeasure, rect: CGRect, otherBytes: Int64, depth: Int, parent: Int64?,
        minimumArea: CGFloat
    ) -> [Tile] {
        guard rect.width > 0, rect.height > 0 else { return [] }
        let sorted = entries.filter { $0.bytes(measure) > 0 }.sorted { $0.bytes(measure) > $1.bytes(measure) }
        var items = Array(sorted.prefix(200))
        var other = otherBytes + sorted.dropFirst(200).reduce(0) { $0 + $1.bytes(measure) }
        let total = Double(items.reduce(0) { $0 + $1.bytes(measure) } + other)
        guard total > 0 else { return [] }
        let areaPerByte = Double(rect.width * rect.height) / total
        while let last = items.last, Double(last.bytes(measure)) * areaPerByte < Double(minimumArea), items.count > 1 {
            other += last.bytes(measure)
            items.removeLast()
        }
        var weights = items.map { Double($0.bytes(measure)) }
        // "Other" goes last regardless of size, as the conventional remainder.
        if other > 0 { weights.append(Double(other)) }
        let rects = squarify(weights, in: rect)
        var tiles: [Tile] = items.enumerated().map { index, entry in
            Tile(
                id: entry.id, key: "\(depth):\(entry.id)", target: parent ?? entry.id, name: entry.name,
                weight: entry.bytes(measure), rect: rects[index], depth: depth)
        }
        if other > 0 {
            tiles.append(
                Tile(
                    id: depth == 0 ? -1 : -2, key: "\(depth):other:\(parent ?? 0)", target: parent,
                    name: "Other items", weight: other, rect: rects[items.count], depth: depth, isOther: true))
        }
        return tiles
    }

    /// Lays out `values` (any positive scale) in order, filling `rect` with rows of near-square tiles.
    static func squarify(_ values: [Double], in rect: CGRect) -> [CGRect] {
        var result = [CGRect](repeating: .zero, count: values.count)
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }
        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { max(0, $0 * scale) }
        var remaining = rect
        var start = 0
        while start < areas.count {
            let side = Double(min(remaining.width, remaining.height))
            var end = start + 1
            var current = worstRatio(areas[start..<end], side: side)
            while end < areas.count {
                let candidate = worstRatio(areas[start...end], side: side)
                if candidate > current { break }
                current = candidate
                end += 1
            }
            let row = areas[start..<end]
            let sum = row.reduce(0, +)
            let last = end == areas.count
            if remaining.width >= remaining.height {
                let width = last ? remaining.width : min(remaining.width, CGFloat(sum / Double(remaining.height)))
                var y = remaining.minY
                for (offset, area) in row.enumerated() {
                    let height =
                        offset == row.count - 1 ? remaining.maxY - y : CGFloat(area / Double(max(width, 0.0001)))
                    result[start + offset] = CGRect(x: remaining.minX, y: y, width: width, height: height)
                    y += height
                }
                remaining = CGRect(
                    x: remaining.minX + width, y: remaining.minY, width: remaining.width - width,
                    height: remaining.height)
            } else {
                let height = last ? remaining.height : min(remaining.height, CGFloat(sum / Double(remaining.width)))
                var x = remaining.minX
                for (offset, area) in row.enumerated() {
                    let width =
                        offset == row.count - 1 ? remaining.maxX - x : CGFloat(area / Double(max(height, 0.0001)))
                    result[start + offset] = CGRect(x: x, y: remaining.minY, width: width, height: height)
                    x += width
                }
                remaining = CGRect(
                    x: remaining.minX, y: remaining.minY + height, width: remaining.width,
                    height: remaining.height - height)
            }
            start = end
        }
        return result
    }

    private static func worstRatio(_ row: ArraySlice<Double>, side: Double) -> Double {
        let sum = row.reduce(0, +)
        guard sum > 0, side > 0, let largest = row.max(), let smallest = row.min(), smallest > 0 else {
            return .infinity
        }
        let sideSquared = side * side
        let sumSquared = sum * sum
        return max(sideSquared * largest / sumSquared, sumSquared / (sideSquared * smallest))
    }
}

/// The folder map. Tiles are hidden from accessibility; the table lists the same items with sizes.
struct DiskTreemap: View {
    var entries: [FileEntry]
    var children: [Int64: [FileEntry]] = [:]
    var measure: ByteMeasure
    var selected: Set<Int64>
    var total: Int64 = 0
    var select: (Int64) -> Void
    var enter: (Int64) -> Void
    @State private var tiles: [Tile] = []
    // Opaque fills keep white labels legible in both appearances and selection states.
    private static let colors: [Color] = [
        Color(red: 0 / 255, green: 107 / 255, blue: 112 / 255),
        Color(red: 36 / 255, green: 89 / 255, blue: 167 / 255),
        Color(red: 84 / 255, green: 67 / 255, blue: 161 / 255),
        Color(red: 125 / 255, green: 55 / 255, blue: 152 / 255),
        Color(red: 151 / 255, green: 80 / 255, blue: 0 / 255),
        Color(red: 0 / 255, green: 109 / 255, blue: 83 / 255),
    ]
    private static let otherColor = Color(red: 112 / 255, green: 117 / 255, blue: 125 / 255)
    private func color(_ tile: Tile) -> Color {
        if tile.isOther && tile.depth == 0 { return Self.otherColor }
        let id = tile.depth == 0 ? tile.id : tile.target ?? 0
        return Self.colors[Int(id.magnitude % UInt64(Self.colors.count))]
    }
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                ForEach(tiles, id: \.key) { tile in
                    tileView(tile)
                        .frame(width: max(0, tile.rect.width - 2), height: max(0, tile.rect.height - 2))
                        .offset(x: tile.rect.minX + 1, y: tile.rect.minY + 1)
                        .help(tile.name + " · " + bytes(tile.weight))
                        .onTapGesture(count: 2) { if let target = tile.target { enter(target) } }
                        .onTapGesture { if let target = tile.target { select(target) } }
                }
                if tiles.isEmpty {
                    ContentUnavailableView("Nothing to show", systemImage: "square.grid.2x2")
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
            .task(
                id:
                    "\(geometry.size)-\(measure)-\(total)-\(entries.map { "\($0.id):\($0.bytes(measure))" }.joined(separator:","))-\(children.keys.sorted())"
            ) {
                let entries = entries
                let children = children
                let measure = measure
                let size = geometry.size
                let total = total
                let result = await Task.detached {
                    TreemapLayout.layout(
                        entries, measure: measure, size: size,
                        otherBytes: max(0, total - entries.reduce(0) { $0 + $1.bytes(measure) }), children: children)
                }.value
                if !Task.isCancelled { tiles = result }
            }
        }.accessibilityHidden(true)
    }
    @ViewBuilder private func tileView(_ tile: Tile) -> some View {
        let shape = RoundedRectangle(
            cornerRadius: min(tile.depth == 0 ? 5 : 3, min(tile.rect.width, tile.rect.height) / 5))
        let isSelected = tile.depth == 0 && selected.contains(tile.id)
        shape
            .fill(tile.depth == 0 ? AnyShapeStyle(color(tile)) : AnyShapeStyle(Color.white.opacity(tile.isOther ? 0.08 : 0.16)))
            .overlay {
                if tile.depth == 1 { shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5) }
            }
            .overlay(alignment: .topLeading) { label(tile) }
            .overlay {
                if isSelected { shape.strokeBorder(Color.primary, lineWidth: 3) }
            }
            .clipShape(shape)
    }
    @ViewBuilder private func label(_ tile: Tile) -> some View {
        let width = tile.rect.width
        let height = tile.rect.height
        if tile.nested {
            HStack(spacing: 6) {
                Text(tile.name).font(.system(size: 11, weight: .semibold))
                Text(bytes(tile.weight)).font(.system(size: 10).monospacedDigit()).opacity(0.85)
            }.foregroundStyle(.white).lineLimit(1).padding(.horizontal, 6).padding(.top, 4)
        } else if width > 70 && height > 38 {
            VStack(alignment: .leading, spacing: 2) {
                Text(tile.name).font(.system(size: tile.depth == 0 ? 12 : 10.5, weight: .semibold))
                Text(bytes(tile.weight)).font(.system(size: tile.depth == 0 ? 10 : 9.5).monospacedDigit()).opacity(0.85)
            }.foregroundStyle(.white).lineLimit(1).padding(tile.depth == 0 ? 7 : 5)
        } else if width > 46 && height > 18 {
            Text(tile.name).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                .padding(.horizontal, 4).padding(.top, 3)
        }
    }
    private func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
}
