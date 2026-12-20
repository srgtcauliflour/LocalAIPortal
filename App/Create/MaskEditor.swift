import SwiftUI
import UIKit

struct BrushStroke {
    var points: [CGPoint] = []
    let width: CGFloat
    let erasing: Bool

    func shape(in size: CGSize) -> CGPath {
        let radius = width * size.width / 2
        let scaled = points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let path = CGMutablePath()
        if let first = scaled.first {
            path.addEllipse(in: CGRect(x: first.x - radius, y: first.y - radius,
                                       width: radius * 2, height: radius * 2))
            if scaled.contains(where: { $0 != first }) {
                let line = CGMutablePath()
                line.addLines(between: scaled)
                // The round cap includes the initial dot.
                return line.copy(strokingWithWidth: radius * 2, lineCap: .round,
                                 lineJoin: .round, miterLimit: 1)
            }
        }
        return path
    }

    static func mask(_ strokes: [Self], size: CGSize) -> UIImage? {
        guard !strokes.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.setFillColor(UIColor.black.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            for stroke in strokes {
                context.setFillColor((stroke.erasing ? UIColor.black : UIColor.white).cgColor)
                context.addPath(stroke.shape(in: size))
                context.fillPath()
            }
        }
    }
}

struct MaskEditor: View {
    let image: UIImage
    let onDone: ([BrushStroke]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [BrushStroke]
    @State private var redo: [BrushStroke] = []
    @State private var current: [CGPoint] = []
    @State private var brush: CGFloat = 0.08
    @State private var erasing = false

    init(image: UIImage, strokes: [BrushStroke], onDone: @escaping ([BrushStroke]) -> Void) {
        self.image = image
        self.onDone = onDone
        _strokes = State(initialValue: strokes)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Text("Paint the area to change. Clear the mask to edit the whole image.")
                    .font(.footnote).foregroundStyle(.secondary)
                GeometryReader { proxy in
                    let scale = min(proxy.size.width / image.size.width,
                                    proxy.size.height / image.size.height)
                    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    Image(uiImage: image).resizable()
                        .frame(width: size.width, height: size.height)
                        .overlay { paintLayer(size) }
                        .clipped()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Picker("Tool", selection: $erasing) {
                    Label("Paint", systemImage: "paintbrush").tag(false)
                    Label("Erase", systemImage: "eraser").tag(true)
                }
                .pickerStyle(.segmented)
                Slider(value: $brush, in: 0.005...0.25) { Text("Brush width") }
                HStack {
                    Button("Undo") { if let s = strokes.popLast() { redo.append(s) } }
                        .disabled(strokes.isEmpty)
                    Spacer()
                    Button("Redo") { if let s = redo.popLast() { strokes.append(s) } }
                        .disabled(redo.isEmpty)
                    Spacer()
                    Button("Clear", role: .destructive) { strokes = []; redo = []; erasing = false }
                        .disabled(strokes.isEmpty)
                }
            }
            .padding()
            .navigationTitle("Edit area")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(strokes)
                        dismiss()
                    }
                }
            }
        }
        .studioShield()
    }

    private func paintLayer(_ size: CGSize) -> some View {
        Canvas { context, canvas in
            let active = BrushStroke(points: current, width: brush, erasing: erasing)
            for stroke in strokes + [active] where !stroke.points.isEmpty {
                context.blendMode = stroke.erasing ? .destinationOut : .normal
                context.fill(Path(stroke.shape(in: canvas)), with: .color(.red))
            }
        }
        .opacity(0.48)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard size.width > 0, size.height > 0 else { return }
                current.append(CGPoint(x: min(1, max(0, value.location.x / size.width)),
                                       y: min(1, max(0, value.location.y / size.height))))
            }
            .onEnded { _ in
                if !current.isEmpty && (!erasing || !strokes.isEmpty) {
                    strokes.append(BrushStroke(points: current, width: brush, erasing: erasing))
                    redo = []
                }
                current = []
            })
    }
}
