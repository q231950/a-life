/// An observed object whose values are only set when they change, so that a
/// view reading one isn't drawn again for an event that left it as it was.
/// The Observation framework tells everyone reading a value of every
/// assignment, equal or not.
@MainActor
protocol SetsIfChanged: AnyObject {}

extension SetsIfChanged {
    /// Sets the value at `keyPath` to `value`, unless it is that already.
    func setIfChanged<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<Self, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
}
