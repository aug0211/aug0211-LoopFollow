// LoopFollow
// ProfileSegmentMoveTests.swift

// Fork-only.

import Foundation
@testable import LoopFollow
import Testing

struct ProfileSegmentMoveTests {
    @Test("a segment can take any free time of the day, and the list stays in order of time")
    func freeStartsAndMove() {
        let first = EditableSegment(seconds: 0, value: 10)
        let ten = EditableSegment(seconds: 36000, value: 11)
        let two = EditableSegment(seconds: 50400, value: 12)
        let added = EditableSegment(seconds: 73800, value: 12)
        let segments = [first, ten, two, added]
        #expect(ProfileSegmentGrid.freeStarts(for: 0, in: segments, segmentSeconds: 1800) == [0])
        let free = ProfileSegmentGrid.freeStarts(for: 3, in: segments, segmentSeconds: 1800)
        #expect(free.first == 1800)
        #expect(free.contains(39600))
        #expect(free.contains(73800))
        #expect(!free.contains(0))
        #expect(!free.contains(36000))
        #expect(!free.contains(50400))
        #expect(free.count == 45)

        // 11:00 AM, between 10:00 AM and 2:00 PM: it takes the value in effect there.
        let moved = ProfileSegmentGrid.move(added.id, to: 39600, in: segments, takingValue: true)
        #expect(moved.map(\.seconds) == [0, 36000, 39600, 50400])
        #expect(moved[2].id == added.id)
        #expect(moved[2].value == 11)
        // One whose value was chosen keeps it.
        let kept = ProfileSegmentGrid.move(two.id, to: 18000, in: segments, takingValue: false)
        #expect(kept.map(\.seconds) == [0, 18000, 36000, 73800])
        #expect(kept[1].value == 12)
        // Not onto another segment's time, and not to midnight.
        #expect(ProfileSegmentGrid.move(added.id, to: 36000, in: segments, takingValue: true) == segments)
        #expect(ProfileSegmentGrid.move(added.id, to: 0, in: segments, takingValue: true) == segments)
        // A time off the grid stays selectable for its own segment.
        let odd = [first, EditableSegment(seconds: 2700, value: 9)]
        #expect(ProfileSegmentGrid.freeStarts(for: 1, in: odd, segmentSeconds: 1800).contains(2700))
    }
}
