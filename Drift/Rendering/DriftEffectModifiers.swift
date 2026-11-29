import SwiftUI

/// Keeping animation data inside the modifier lets SwiftUI interpolate uniforms.
/// A shader is completely bypassed at rest and when motion/effects are disabled.
struct DriftRefraction: ViewModifier, Animatable {
    var progress: Double
    let size: CGSize
    let incoming: Bool
    let enabled: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.distortionEffect(
            ShaderLibrary.driftRefraction(
                .float2(Float(size.width), Float(size.height)),
                .float(Float(progress)),
                .float(incoming ? 1 : 0)
            ),
            maxSampleOffset: CGSize(width: 18, height: 18),
            isEnabled: enabled && progress > 0 && progress < 1
        )
    }
}

struct DriftSaveWave: ViewModifier, Animatable {
    var progress: Double
    let size: CGSize
    let enabled: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.distortionEffect(
            ShaderLibrary.driftSaveRipple(
                .float2(Float(size.width), Float(size.height)),
                .float(Float(progress))
            ),
            maxSampleOffset: CGSize(width: 6, height: 6),
            isEnabled: enabled && progress > 0 && progress < 1
        )
    }
}
