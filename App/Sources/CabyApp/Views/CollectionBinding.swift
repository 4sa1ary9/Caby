import SwiftUI

extension Binding {
    func membership<Element: Hashable & Sendable>(of element: Element) -> Binding<Bool> where Value == Set<Element> {
        Binding<Bool>(
            get: { wrappedValue.contains(element) },
            set: { selected in
                if selected { wrappedValue.insert(element) }
                else { wrappedValue.remove(element) }
            }
        )
    }

    func membership<Element: Equatable & Sendable>(of element: Element) -> Binding<Bool> where Value == [Element] {
        Binding<Bool>(
            get: { wrappedValue.contains(element) },
            set: { selected in
                if selected {
                    if !wrappedValue.contains(element) { wrappedValue.append(element) }
                } else {
                    wrappedValue.removeAll { $0 == element }
                }
            }
        )
    }
}
