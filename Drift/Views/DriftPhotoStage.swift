import SwiftUI

struct DriftPhotoStage: View {
    let photo: DriftPhoto
    let previous: DriftPhoto?
    let transitionProgress: Double
    let saveProgress: Double
    let effects: Bool
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let isActive: Bool
    let isTransitioning: Bool
    let isSaveAnimating: Bool
    let canGoBack: Bool
    let onNext: () -> Void
    let onBack: () -> Void

    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var liveMagnification: CGFloat = 1
    @GestureState private var livePan: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                Color.black
                if !reduceTransparency {
                    if let previous {
                        ambient(previous.preview, size: size)
                            .opacity(1 - transitionProgress)
                    }
                    ambient(photo.preview, size: size)
                        .opacity(transitionProgress)
                }
                ZStack {
                    if let previous {
                        still(previous.preview, size: size)
                            .modifier(DriftRefraction(progress: transitionProgress, size: size,
                                                     incoming: false, enabled: effects))
                            .opacity(1 - transitionProgress)
                            .scaleEffect(effects ? 1 + transitionProgress * 0.018 : 1)
                            .accessibilityHidden(true)
                    }
                    still(photo.preview, size: size)
                        .modifier(DriftRefraction(progress: transitionProgress, size: size,
                                                 incoming: true, enabled: effects))
                        .modifier(DriftSaveWave(progress: saveProgress, size: size, enabled: effects))
                        .opacity(transitionProgress)
                        .scaleEffect(effects ? 1.018 - transitionProgress * 0.018 : 1)
                        .accessibilityHidden(true)
                    if photo.isAnimated && !isTransitioning && !isSaveAnimating {
                        DriftAnimatedPhoto(fileURL: photo.fileURL, preview: photo.preview,
                                           isPlaying: isActive && !reduceMotion)
                            .frame(width: size.width, height: size.height)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .scaleEffect(min(5, max(1, zoom * liveMagnification)))
                .offset(x: pan.width + livePan.width, y: pan.height + livePan.height)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(dragGesture(size: size))
            .simultaneousGesture(zoomGesture(size: size))
            .onTapGesture(count: 2) {
                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                    zoom = zoom > 1.05 ? 1 : 2.4
                    pan = .zero
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photo")
            .accessibilityValue("\(photo.id), \(photo.dimensionsText)\(photo.isAnimated ? ", animated" : "")")
            .accessibilityHint("Use the actions to change images or zoom.")
            .accessibilityIdentifier("drift.photo")
            .accessibilityAddTraits(.isImage)
            .accessibilityAction(named: Text("Next image"), onNext)
            .accessibilityAction(named: Text("Previous image")) {
                if canGoBack { onBack() }
            }
            .accessibilityAction(named: Text(zoom > 1.05 ? "Zoom out" : "Zoom in")) {
                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                    zoom = zoom > 1.05 ? 1 : 2.4
                    pan = .zero
                }
            }
            .accessibilityAction(named: Text("Reset zoom")) {
                zoom = 1
                pan = .zero
            }
            .onChange(of: photo.id) { _, _ in
                zoom = 1
                pan = .zero
            }
            .onChange(of: size) { _, _ in
                zoom = 1
                pan = .zero
            }
        }
    }

    private func still(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size.width, height: size.height)
    }

    private func ambient(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(.low)
            .aspectRatio(contentMode: .fill)
            .frame(width: size.width, height: size.height)
            .clipped()
            .blur(radius: 46)
            .opacity(0.24)
            .overlay(Color.black.opacity(0.24))
            .accessibilityHidden(true)
    }

    private func zoomGesture(size: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($liveMagnification) { value, state, _ in state = value.magnification }
            .onEnded { value in
                zoom = min(5, max(1, zoom * value.magnification))
                pan = clamped(pan, size: size)
            }
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($livePan) { value, state, _ in
                if zoom > 1.05 { state = value.translation }
            }
            .onEnded { value in
                if zoom > 1.05 {
                    pan = clamped(CGSize(width: pan.width + value.translation.width,
                                         height: pan.height + value.translation.height), size: size)
                } else if abs(value.translation.width) > 64 &&
                            abs(value.translation.width) > abs(value.translation.height) * 1.15 {
                    if value.translation.width < 0 { onNext() }
                    else if canGoBack { onBack() }
                }
            }
    }

    private func clamped(_ offset: CGSize, size: CGSize) -> CGSize {
        guard zoom > 1.05 else { return .zero }
        let imageRatio = CGFloat(photo.pixelWidth) / CGFloat(max(1, photo.pixelHeight))
        let viewRatio = size.width / max(1, size.height)
        let imageWidth = imageRatio > viewRatio ? size.width : size.height * imageRatio
        let imageHeight = imageRatio > viewRatio ? size.width / imageRatio : size.height
        let maxX = max(0, (imageWidth * zoom - size.width) / 2)
        let maxY = max(0, (imageHeight * zoom - size.height) / 2)
        return CGSize(width: min(maxX, max(-maxX, offset.width)),
                      height: min(maxY, max(-maxY, offset.height)))
    }
}
