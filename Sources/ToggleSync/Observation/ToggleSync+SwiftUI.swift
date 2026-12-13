#if canImport(SwiftUI)
    import SwiftUI

    extension ToggleSync {
        /// A binding to the item's value, for controls such as `Toggle` (FR-21). Setting it sets the
        /// value at once and sends it.
        public func binding(for id: ID) -> Binding<Bool> {
            Binding(
                get: { self.isOn(id) },
                set: { self.set(id, to: $0) }
            )
        }
    }
#endif
