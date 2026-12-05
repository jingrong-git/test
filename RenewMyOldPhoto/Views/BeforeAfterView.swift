import SwiftUI

/// Shows the original and restored photo on top of each other with a
/// draggable divider: left of the divider is the original, right is restored.
struct BeforeAfterView: View {
    let before: CGImage
    let after: CGImage?
    var isRendering: Bool = false

    @State private var split: CGFloat = 0.5

    private var aspectRatio: CGFloat {
        CGFloat(before.width) / CGFloat(max(before.height, 1))
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                photo(after ?? before)

                photo(before)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: size.width * split)
                    }

                // Divider and handle
                Rectangle()
                    .fill(.white)
                    .frame(width: 2, height: size.height)
                    .shadow(radius: 2)
                    .position(x: size.width * split, y: size.height / 2)

                Image(systemName: "arrow.left.and.right.circle.fill")
                    .font(.system(size: 34))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.black.opacity(0.7), .white)
                    .shadow(radius: 3)
                    .position(x: size.width * split, y: size.height / 2)

                HStack {
                    label("Original")
                    Spacer()
                    if isRendering {
                        ProgressView().controlSize(.small).padding(6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    label("Restored")
                }
                .padding(10)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        split = min(max(value.location.x / max(size.width, 1), 0), 1)
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Before and after comparison")
            .accessibilityValue("\(Int(split * 100)) percent original")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: split = min(split + 0.1, 1)
                case .decrement: split = max(split - 0.1, 0)
                @unknown default: break
                }
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
    }

    private func photo(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
    }
}
