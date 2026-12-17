import AVFoundation
import SwiftUI
import UIKit

/// Camera availability and permission.
@MainActor
enum CameraAccess {
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    /// Shows the system prompt the first time; returns whether the camera may be used.
    static func request() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }
}

/// The system camera, for taking a photo of what a to-do is about.
struct CameraPicker: UIViewControllerRepresentable {
    let onPick: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, dismiss: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onPick: (UIImage) -> Void
        private let dismiss: () -> Void

        init(onPick: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
            self.onPick = onPick
            self.dismiss = dismiss
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onPick(image)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}

/// A to-do's photos, full screen: swipe between them; pinch or double-tap to zoom.
struct PhotoViewer: View {
    let images: [UIImage?]
    @Environment(\.dismiss) private var dismiss
    @State private var page: Int

    init(images: [UIImage?], startAt index: Int = 0) {
        self.images = images
        _page = State(initialValue: min(max(index, 0), max(images.count - 1, 0)))
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            if images.count > 1 {
                TabView(selection: $page) {
                    ForEach(images.indices, id: \.self) { index in
                        ZoomablePhoto(image: images[index], label: "Photo \(index + 1) of \(images.count)")
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .ignoresSafeArea(edges: .bottom)
            } else {
                ZoomablePhoto(image: images.first ?? nil, label: "Task photo")
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.2)))
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .padding(.trailing, 12)
            .accessibilityLabel("Close photo")
        }
    }
}

/// One photo in the viewer, with its own zoom.
private struct ZoomablePhoto: View {
    let image: UIImage?
    let label: String
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale * pinch)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gesture(
                    MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                scale = min(max(scale * value.magnification, 1), 4)
                            }
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        scale = scale > 1 ? 1 : 2.5
                    }
                }
                .accessibilityLabel(label)
        } else {
            Text("This photo can't be shown.")
                .font(.rounded(.body, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The to-do's photos in the task sheet (up to `TaskItem.maxPhotos`): tap one to see it full
/// size, ✕ to remove it, ＋ to take or choose more (several at once from the library).
struct TaskPhotoPanel: View {
    let images: [UIImage?]
    let isLoading: Bool
    let onTake: () -> Void
    let onChoose: () -> Void
    let onView: (Int) -> Void
    let onRemove: (Int) -> Void

    private static let tile: CGFloat = 96

    private var canAddMore: Bool { images.count < TaskItem.maxPhotos }

    var body: some View {
        if images.isEmpty && !isLoading {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    if CameraAccess.isAvailable {
                        PhotoSourceButton(emoji: "📸", title: "Take Photo", action: onTake)
                    }
                    PhotoSourceButton(emoji: "🖼️", title: "Choose Photos", action: onChoose)
                }
                Text("Add up to \(TaskItem.maxPhotos) photos · choose several at once")
                    .font(.rounded(.caption, weight: .semibold))
                    .foregroundStyle(Palette.inkSoft)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(images.indices, id: \.self) { index in
                            photoTile(index)
                        }
                        if isLoading {
                            ProgressView()
                                .tint(Palette.hotPink)
                                .frame(width: Self.tile, height: Self.tile)
                                .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(Color(hex: 0xFFF1F7)))
                                .accessibilityLabel("Getting your photos")
                        } else if canAddMore {
                            addTile
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 2)
                }
                .scrollClipDisabled()
                Text(images.count >= TaskItem.maxPhotos
                     ? "\(images.count) of \(TaskItem.maxPhotos) photos · that's the most"
                     : "\(images.count) of \(TaskItem.maxPhotos) photos · tap one to see it")
                    .font(.rounded(.caption, weight: .semibold))
                    .foregroundStyle(Palette.inkSoft)
            }
        }
    }

    private func photoTile(_ index: Int) -> some View {
        Button {
            onView(index)
        } label: {
            Group {
                if let image = images[index] {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color(hex: 0xFFF1F7)
                }
            }
            .frame(width: Self.tile, height: Self.tile)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white, lineWidth: 3)
            )
            .shadow(color: Palette.hotPink.opacity(0.25), radius: 6, x: 0, y: 3)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Photo \(index + 1) of \(images.count)")
        .accessibilityHint("Shows the photo full size")
        .overlay(alignment: .topTrailing) {
            Button {
                Haptics.tap()
                withAnimation(.snappy) { onRemove(index) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Color.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Palette.hotPink))
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.86))
            .offset(x: 10, y: -10)
            .accessibilityLabel("Remove photo \(index + 1)")
        }
    }

    /// ＋: take a photo or choose more from the library.
    private var addTile: some View {
        Menu {
            if CameraAccess.isAvailable {
                Button(action: onTake) {
                    Label { Text("Take Photo") } icon: { Image("CameraInline") }
                }
            }
            Button("Choose from Library", systemImage: "photo.on.rectangle", action: onChoose)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .bold))
                Text("Add")
                    .font(.rounded(.caption, weight: .bold))
            }
            .foregroundStyle(Palette.hotPink)
            .frame(width: Self.tile, height: Self.tile)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: 0xFFF1F7)))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Palette.bubblegum.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            )
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Add photos")
    }
}

private struct PhotoSourceButton: View {
    let emoji: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 6) {
                EmojiArt(emoji: emoji, size: 28)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.rounded(.subheadline, weight: .bold))
                    .foregroundStyle(Palette.berry)
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(hex: 0xFFF1F7))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Palette.bubblegum.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}
