// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import Foundation
import Darwin

struct Item: Identifiable {
    let id: Int
    let name: String
    let bytes: String
    let policy: String
}
struct NativeTable: View {
    let items: [Item]
    var body: some View {
        Table(items) {
            TableColumn("Name") { item in Text(item.name) }
            TableColumn("Reported bytes") { item in Text(item.bytes) }
            TableColumn("Backup policy") { item in Text(item.policy) }
        }.frame(width:1000,height:600).accessibilityLabel("Files with separate backup policy")
    }
}
struct NativeCanvas: View {
    let count: Int
    var body: some View {
        Canvas { context, size in
            for i in 0..<count {
                let x = CGFloat(i % 40) * size.width / 40
                let y = CGFloat(i / 40) * size.height / CGFloat((count+39)/40)
                let rect = CGRect(x:x,y:y,width:size.width/40-1,height:size.height/CGFloat((count+39)/40)-1)
                context.fill(Path(rect),with:.color(i % 3 == 0 ? .blue : .orange))
            }
        }.frame(width:1000,height:600).accessibilityLabel("Treemap; equivalent items available in file table")
    }
}
@MainActor final class TableSource: NSObject,NSTableViewDataSource,NSTableViewDelegate {
    var items: [Item]
    init(_ items:[Item]) { self.items=items }
    func numberOfRows(in tableView:NSTableView)->Int { items.count }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
        let item=items[row]
        let value = tableColumn?.identifier.rawValue == "name" ? item.name : tableColumn?.identifier.rawValue == "bytes" ? item.bytes : item.policy
        return NSTextField(labelWithString:value)
    }
}
@MainActor final class TileView: NSView {
    let count:Int
    init(_ count:Int) {self.count=count; super.init(frame:NSRect(x:0,y:0,width:1000,height:600)); setAccessibilityLabel("Treemap; equivalent items available in file table")}
    required init?(coder:NSCoder) { fatalError() }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        for i in 0..<count {
            (i % 3 == 0 ? NSColor.systemBlue:NSColor.systemOrange).setFill()
            NSRect(x:CGFloat(i%40)*bounds.width/40,y:CGFloat(i/40)*bounds.height/CGFloat((count+39)/40),width:bounds.width/40-1,height:bounds.height/CGFloat((count+39)/40)-1).fill()
        }
    }
}
@MainActor func ms()->Double {Double(DispatchTime.now().uptimeNanoseconds)/1_000_000}
func p95(_ x:[Double])->Double { x.sorted()[Int(ceil(Double(x.count)*0.95))-1] }
@MainActor func bitmap(_ view:NSView)->NSBitmapImageRep? {
    guard let result=view.bitmapImageRepForCachingDisplay(in:view.bounds) else {return nil}
    view.cacheDisplay(in:view.bounds,to:result)
    return result
}
@main @MainActor struct Main {
    static func main() throws {
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let arguments=CommandLine.arguments
        let output=URL(fileURLWithPath:arguments[arguments.firstIndex(of:"--output")!+1])
        var metrics:[String:Any]=[:]
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:600),styleMask:[.titled],backing:.buffered,defer:false)
        window.title="Dirlume offscreen investigation"
        for rowCount in [200,2000] {
            let items=(0..<rowCount).map {Item(id:$0,name:"file-\($0)-測定",bytes:String($0*4096),policy:$0%3==0 ? "Excluded":"Eligible")}
            for framework in ["AppKit","SwiftUI"] {
                var create:[Double]=[], raster:[Double]=[], layout:[Double]=[], axChildren=0, selected:Int = -1, source:TableSource?
                for iteration in 0..<15 {
                    autoreleasepool {
                        let start=ms()
                        let view:NSView
                        if framework=="AppKit" {
                            let table=NSTableView(frame:NSRect(x:0,y:0,width:1000,height:600))
                            source=TableSource(items); table.delegate=source;table.dataSource=source
                            for (name,width) in [("name",500.0),("bytes",200.0),("policy",200.0)] {
                                let column=NSTableColumn(identifier:NSUserInterfaceItemIdentifier(name));column.title=name;column.width=width;table.addTableColumn(column)
                            }
                            table.rowHeight=20;table.setAccessibilityLabel("Files with separate backup policy")
                            let scroll=NSScrollView(frame:NSRect(x:0,y:0,width:1000,height:600))
                            scroll.documentView=table;scroll.hasVerticalScroller=true;view=scroll
                            table.selectRowIndexes(IndexSet(integer:20),byExtendingSelection:false);selected=table.selectedRow
                        } else {
                            view=NSHostingView(rootView:NativeTable(items:items))
                            view.frame=NSRect(x:0,y:0,width:1000,height:600)
                        }
                        window.contentView=view
                        create.append(ms()-start)
                        let layoutStart=ms();view.layoutSubtreeIfNeeded();layout.append(ms()-layoutStart)
                        // No visible window, display pacing, event dispatch or human feedback is measured.
                        let rasterStart=ms();let image=bitmap(view);raster.append(ms()-rasterStart)
                        axChildren=view.accessibilityChildren()?.count ?? 0
                        if iteration==14,let png=image?.representation(using:.png,properties:[:]) {
                            try? png.write(to:output.deletingLastPathComponent().appendingPathComponent("table-\(framework.lowercased())-\(rowCount).png"))
                        }
                        window.contentView=nil
                    }
                }
                metrics["\(framework)-table-\(rowCount)"]=["rows_in_model":rowCount,"visible_height_points":600,"creation_p95_ms":p95(create),"layout_p95_ms":p95(layout),"offscreen_raster_p95_ms":p95(raster),"accessibility_root_child_count":axChildren,"programmatic_selected_row":selected,"window_was_visible":false]
            }
        }
        for framework in ["AppKit","SwiftUI"] {
            var samples:[Double]=[]
            for i in 0..<30 {
                autoreleasepool {
                    let view:NSView=framework=="AppKit" ? TileView(2000):NSHostingView(rootView:NativeCanvas(count:2000))
                    view.frame=NSRect(x:0,y:0,width:1000,height:600);window.contentView=view
                    view.layoutSubtreeIfNeeded()
                    let start=ms();let image=bitmap(view);samples.append(ms()-start)
                    if i==29,let png=image?.representation(using:.png,properties:[:]) {try? png.write(to:output.deletingLastPathComponent().appendingPathComponent("treemap-\(framework.lowercased()).png"))}
                    window.contentView=nil
                }
            }
            metrics["\(framework)-treemap"]=["rectangles":2000,"offscreen_raster_p95_ms":p95(samples),"window_was_visible":false]
        }
        var usage=rusage();getrusage(RUSAGE_SELF,&usage)
        let report:[String:Any]=["framework_metrics":metrics,"process_peak_rss_bytes":usage.ru_maxrss,"trials":15,
            "limits":["offscreen NSWindow-attached views only","not input-to-display or actual display pacing","AX child count is not VoiceOver/task usability acceptance","framework caches and shared process peak RSS cannot isolate each view's memory"]]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:output)
        print("offscreen native view probe completed")
        window.close()
    }
}
