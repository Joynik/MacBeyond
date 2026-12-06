struct CleaningExitGesture {
    private var presses = 0
    private var lastPress: UInt64 = 0
    private var isDown = false

    mutating func update(pressed: Bool, at time: UInt64) -> Bool {
        guard pressed != isDown else { return false }
        isDown = pressed
        if pressed {
            presses = time >= lastPress && time - lastPress <= 1_000_000_000 ? presses + 1 : 1
            lastPress = time
            return false
        }
        return presses == 5
    }

    mutating func interrupt() {
        presses = 0
    }
}
