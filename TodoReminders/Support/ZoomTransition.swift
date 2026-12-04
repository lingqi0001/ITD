import SwiftUI

// The Android "fluid zoom" (GlasmioFluidZoomHost): a tapped row grows into the full-screen card and
// shrinks back into the row on dismiss, with drag-to-dismiss. iOS 18's zoom navigation transition is
// the native equivalent; iOS 17 falls back to the regular push.

extension View {
    /// Marks the row a zoom transition starts from.
    @ViewBuilder
    func zoomSource<ID: Hashable>(id: ID, in namespace: Namespace.ID, cornerRadius: CGFloat = 16) -> some View {
        if #available(iOS 18.0, *) {
            self.matchedTransitionSource(id: id, in: namespace) { source in
                source.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            self
        }
    }

    /// Same as above with an explicit shape, for a row inside a grouped card whose corners depend on
    /// where it sits in the group.
    @ViewBuilder
    func zoomSource<ID: Hashable, S: Shape>(id: ID, in namespace: Namespace.ID, shape: S) -> some View {
        if #available(iOS 18.0, *) {
            // The source configuration only takes RoundedRectangle clips, so clip the row itself.
            self.clipShape(shape).matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// Makes a pushed page zoom out of the row registered with the same id.
    @ViewBuilder
    func zoomDestination<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            self.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}

/// Smoothstep-shaped entrance used by the lifted cards on pre-iOS 18 fallback (iOS 18+ uses the native zoom transition).
struct LiftedCardEntrance: ViewModifier {
    @State private var shown = false
    var distance: CGFloat = 90

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
        } else {
            content
                .opacity(shown ? 1 : 0)
                .offset(y: shown ? 0 : distance)
                .scaleEffect(shown ? 1 : 0.96, anchor: .top)
                .onAppear {
                    withAnimation(.spring(response: 0.52, dampingFraction: 0.86).delay(0.05)) { shown = true }
                }
        }
    }
}

extension View {
    func liftedCardEntrance(distance: CGFloat = 90) -> some View {
        modifier(LiftedCardEntrance(distance: distance))
    }
}

private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Namespace of the enclosing stack's zoom transitions, for rows built in child views.
    var zoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

extension View {
    /// `zoomSource` using the namespace from the environment (no-op without one).
    @ViewBuilder
    func zoomSourceIfAvailable<ID: Hashable>(id: ID, in namespace: Namespace.ID?, cornerRadius: CGFloat = 16) -> some View {
        if let namespace {
            zoomSource(id: id, in: namespace, cornerRadius: cornerRadius)
        } else {
            self
        }
    }
}
