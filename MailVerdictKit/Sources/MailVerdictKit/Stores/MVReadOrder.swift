/// Orders the reads of one value whose answers can arrive out of order: each read is numbered when
/// it starts, and only one newer than the last taken is taken.
struct MVReadOrder {
    private var started = 0
    private var taken = 0

    mutating func begin() -> Int {
        started += 1
        return started
    }

    mutating func take(_ read: Int) -> Bool {
        guard read > taken else { return false }
        taken = read
        return true
    }

    /// For a change made here, which a read already under way does not know of.
    mutating func discardUnderWay() {
        taken = started
    }
}
