import Foundation
import AVFoundation

/// Consume the selected stream's native EXT-X-DATERANGE metadata. No manifest
/// rewriting, timing heuristics or inference from filenames and discontinuities.
final class AdMarkers: NSObject, AVPlayerItemMetadataCollectorPushDelegate {
    struct Mark: Equatable {
        let id:String
        let label:String
        let start:Date
        let end:Date?
    }
    struct Interval:Equatable {
        let id:String
        let start:Double
        let end:Double
    }
    private var marks:[Mark] = []
    private var collector:AVPlayerItemMetadataCollector?
    private weak var attached:AVPlayerItem?
    private var visited:Set<String> = []
    private var origin:Date?
    private var invalidClock = false
    private(set) var confirmed:[Interval] = []
    func attach(_ item:AVPlayerItem) {
        let reader = AVPlayerItemMetadataCollector(identifiers:nil,classifyingLabels:nil)
        reader.setDelegate(self,queue:.main)
        collector = reader
        attached = item
        item.add(reader)
    }
    func detach() {
        if let collector {
            collector.setDelegate(nil,queue:nil)
            attached?.remove(collector)
        }
        attached = nil
        collector = nil
    }
    func metadataCollector(_ metadataCollector:AVPlayerItemMetadataCollector,
        didCollect metadataGroups:[AVDateRangeMetadataGroup],
        indexesOfNewGroups:IndexSet,indexesOfModifiedGroups:IndexSet) {
        guard metadataCollector === collector else {return}
        marks = metadataGroups.map { Mark(id:$0.uniqueID ?? "",label:$0.classifyingLabel ?? "",start:$0.startDate,end:$0.endDate) }
        origin = nil
        confirmed = []
    }
    static func verified(_ marks:[Mark],origin:Date,duration:Double) -> [Interval] {
        guard duration.isFinite,duration>0,marks.count<=300 else {return []}
        let validClasses:Set<String> = ["advertisement","ad","广告"]
        var result:[Interval] = []
        for mark in marks {
            guard validClasses.contains(mark.label.lowercased()),!mark.id.isEmpty,let finish = mark.end,
                  marks.filter({$0.id == mark.id}).count == 1 else {continue}
            let start = mark.start.timeIntervalSince(origin),end = finish.timeIntervalSince(origin)
            guard start.isFinite,end.isFinite,start >= 0,end <= duration,
                  end-start >= 0.25,end-start <= 180,end-start < duration/2 else {continue}
            // Disallow a range if another marker could describe the same part of the program.
            let overlaps = marks.contains { other in
                other.id != mark.id && other.start < finish && (other.end ?? .distantFuture) > mark.start
            }
            if !overlaps {result.append(Interval(id:mark.id,start:start,end:end))}
        }
        return result.sorted{$0.start<$1.start}
    }
    func update(item:AVPlayerItem,seconds:Double,duration:Double) -> Interval? {
        guard item === attached,!invalidClock,!marks.isEmpty,seconds.isFinite,
              duration.isFinite,duration>0,let clock = item.currentDate() else {return nil}
        let zero = clock.addingTimeInterval(-seconds)
        guard let origin else {
            self.origin = zero
            return nil
        }
        guard abs(zero.timeIntervalSince(origin)) < 0.025 else {
            invalidClock = true;confirmed = [];return nil
        }
        if confirmed.isEmpty {confirmed = Self.verified(marks,origin:origin,duration:duration)}
        guard let entry = confirmed.first(where:{$0.start <= seconds && seconds < $0.end-0.12}),
              !visited.contains(entry.id) else {return nil}
        visited.insert(entry.id)
        return entry
    }
    func offset(at position:Double) -> Double {
        confirmed.filter{$0.end <= position + 0.02}.reduce(0){$0 + $1.end - $1.start}
    }
    func inside(_ position:Double) -> Bool {
        confirmed.contains{$0.start <= position && position < $0.end}
    }
}
