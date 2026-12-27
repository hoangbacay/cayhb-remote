/// Decides how many pictures a second this Mac makes. Twice as many look smoother, but only where
/// everything keeps up: an old Mac that tries too much shows fewer. So it tries, sees, and goes back.
public struct Pace {
    public static let slow = 30, fast = 60

    private static let moving = 20 // pictures in a second at the slow rate, or nobody would see a difference
    private static let quick = 1.0 / 60 // seconds for one picture in the encoder
    private static let tooLong = 1.5 / 60
    private static let enough = 3000, tooLittle = 2000 // kbit a second on the network
    private static let hiccups = 3 // pictures in a second for which there was no room
    private static let inVain = 15..<40 // pictures in a second at the fast rate, as many as at the slow one
    private static let settled = 10 // seconds that were better
    private static let rests = (first: 5.0, longest: 120.0) // seconds before it tries again

    public private(set) var rate = slow

    // The second that is being judged
    private var start = 0.0
    private var pictures = 0, dropped = 0, finished = 0
    private var spent = 0.0

    private var kbps = 0
    private var hot = false
    private var rest = rests.first
    private var notBefore = 0.0
    private var better = 0, wasted = 0 // seconds at the fast rate, and those in a row for nothing

    public init() {}

    /// The screen looks different.
    public mutating func came(_ now: Double, hot: Bool) {
        self.hot = hot
        judge(now)
        pictures += 1
    }

    /// There was no room in the encoder.
    public mutating func late(_ now: Double) {
        dropped += 1
        judge(now)
    }

    /// The encoder has finished a picture.
    public mutating func done(_ now: Double, took: Double) {
        finished += 1
        spent += took
        judge(now)
    }

    public mutating func network(kbps: Int) { self.kbps = kbps }

    private mutating func judge(_ now: Double) {
        let average = finished > 0 ? spent / Double(finished) : 0
        if rate == Self.fast, hot || kbps < Self.tooLittle || dropped > Self.hiccups || finished >= 10 && average > Self.tooLong {
            goBack(now)
            return begin(now)
        }
        guard now - start >= 1 else { return }
        let moved = now - start < 1.5 // all the time
        if rate == Self.fast {
            wasted = moved && Self.inVain.contains(pictures) ? wasted + 1 : 0
            if pictures >= Self.inVain.upperBound { better += 1 }
            if better >= Self.settled { rest = Self.rests.first }
            if wasted == 2 { goBack(now) } // one alone may be the end of a movement
        } else if now >= notBefore, moved, pictures >= Self.moving, finished >= Self.moving, dropped == 0,
                  average < Self.quick, kbps >= Self.enough, !hot {
            rate = Self.fast
            (better, wasted) = (0, 0)
        }
        begin(now)
    }

    private mutating func goBack(_ now: Double) {
        rate = Self.slow
        notBefore = now + rest
        rest = min(rest * 2, Self.rests.longest)
    }

    private mutating func begin(_ now: Double) {
        (start, pictures, dropped, finished, spent) = (now, 0, 0, 0, 0)
    }
}
