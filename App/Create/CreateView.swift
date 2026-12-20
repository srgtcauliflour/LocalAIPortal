import PhotosUI
import SwiftUI
import UIKit

private struct Variation: Identifiable {
    let id = UUID()
    let image: UIImage
    let seed: UInt32
    var saved: GalleryItem?
}

private enum Finish: String, CaseIterable {
    case custom = "As written", ink = "Ink", paint = "Painting", cel = "Cel shading"

    func apply(to prompt: String) -> String {
        switch self {
        case .custom: return prompt
        case .ink: return "Graphic novel illustration, ink contours, crosshatching, " + prompt
        case .paint: return "Digital painting, expressive brushwork, rich colours, " + prompt
        case .cel: return "Cel-shaded illustration, clean line art, flat colour, " + prompt
        }
    }
}

struct CreateView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: ModelStore
    @EnvironmentObject private var engine: ImageEngine
    @EnvironmentObject private var chat: ChatEngine
    @EnvironmentObject private var gallery: GalleryStore
    @FocusState private var typing: Bool

    @State private var prompt = ""
    @State private var negative = ""
    @State private var finish = Finish.custom
    @State private var steps = 20.0
    @State private var guidance = 7.5
    @State private var randomSeed = true
    @State private var seedText = "42"
    @State private var strength = 0.6
    @State private var count = 1
    @State private var feather = 0.008

    @State private var picker: PhotosPickerItem?
    @State private var importing = false
    @State private var source: UIImage?
    @State private var strokes: [BrushStroke] = []
    @State private var showMask = false
    @State private var showGallery = false
    @State private var clearSession = false

    @State private var variants: [Variation] = []
    @State private var current = 0
    @State private var original: UIImage?
    @State private var comparing = false
    @State private var saving = false
    @State private var message: String?

    private var models: [InstalledModel] { store.models(.image) }
    private var selected: InstalledModel? {
        models.first { $0.id == settings.imageModelID } ?? models.first
    }
    private var busy: Bool { engine.isBusy || importing || saving }
    private var missingEncoder: Bool { source != nil && selected?.supportsEditing != true }

    var body: some View {
        NavigationStack {
            Group {
                if models.isEmpty && variants.isEmpty {
                    ScrollView {
                        StarterCard().padding().padding(.top, 24)
                        Text("You can also choose a different model in Models.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    studio
                }
            }
            .navigationTitle("Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") { clearSession = true }.disabled(busy)
                        .confirmationDialog("Clear prompts, source and previews?", isPresented: $clearSession) {
                            Button("Clear session", role: .destructive) {
                                prompt = ""
                                negative = ""
                                replaceSource(nil)
                                variants = []
                                current = 0
                                original = nil
                                comparing = false
                                seedText = "42"
                                randomSeed = true
                                finish = .custom
                                message = nil
                            }
                        } message: { Text("Saved gallery images will stay on this iPhone.") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showGallery = true } label: {
                        Label("Gallery", systemImage: "photo.on.rectangle")
                    }.disabled(busy)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = false }
                }
            }
            .sheet(isPresented: $showGallery) {
                GalleryView { replaceSource($0) }
            }
            .fullScreenCover(isPresented: $showMask) {
                if let source {
                    MaskEditor(image: source, strokes: strokes) { strokes = $0 }
                }
            }
            .onChange(of: picker) { _, item in
                guard let item else { return }
                importPhoto(item)
            }
        }
    }

    private var studio: some View {
        Form {
            Section {
                Picker("Model", selection: Binding(get: { selected?.id ?? "" },
                                                   set: { settings.imageModelID = $0 })) {
                    ForEach(models) { model in
                        Text(model.displayName + (model.supportsEditing ? " · Edit" : " · Text only"))
                            .tag(model.id)
                    }
                }
                TextField("Describe the finished image", text: $prompt, axis: .vertical)
                    .lineLimit(2...6).focused($typing).autocorrectionDisabled()
                TextField("Avoid (optional)", text: $negative, axis: .vertical)
                    .lineLimit(1...4).focused($typing).autocorrectionDisabled()
                Picker("Style", selection: $finish) {
                    ForEach(Finish.allCases, id: \.self) { style in Text(style.rawValue).tag(style) }
                }
            } header: {
                Label("On device · Manual save", systemImage: "lock.fill")
            }
            .disabled(busy)

            editControls.disabled(busy)
            renderControls
            results
            options.disabled(busy)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var editControls: some View {
        Section {
            PhotosPicker(selection: $picker, matching: .images) {
                Label(source == nil ? "Start from an image" : "Replace image", systemImage: "photo")
            }
            if importing { ProgressView("Preparing image…") }
            if let source {
                HStack(spacing: 16) {
                    Image(uiImage: source).resizable().scaledToFit()
                        .frame(width: 88, height: 88)
                    VStack(alignment: .leading, spacing: 14) {
                        Button(strokes.isEmpty ? "Paint edit area" : "Adjust mask") { showMask = true }
                        Button("Remove image", role: .destructive) { replaceSource(nil) }
                    }.buttonStyle(.borderless)
                }
                VStack(alignment: .leading) {
                    Text("Change amount · \(Int((strength * 100).rounded()))%")
                    Slider(value: $strength, in: 0.1...0.95, step: 0.05)
                }
                if !strokes.isEmpty {
                    VStack(alignment: .leading) {
                        Text("Edge softness · \(Int((feather * source.size.width).rounded())) px")
                        Slider(value: $feather, in: 0...0.025, step: 0.001)
                    }
                }
                if missingEncoder {
                    Text("This model has no VAE encoder. Select a model marked Edit or remove the source.")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
        }
    }

    private var renderControls: some View {
        Section {
            if engine.isBusy {
                VStack(alignment: .leading, spacing: 8) {
                    if case .loading(let name) = engine.state {
                        ProgressView("Loading \(name)…")
                    } else {
                        ProgressView(value: engine.progress)
                        Text(engine.progressText).font(.caption).monospacedDigit()
                    }
                    Button(engine.stopping ? "Stopping after current operation…" : "Cancel",
                           role: .destructive) { engine.cancel() }
                        .disabled(engine.stopping).buttonStyle(.borderless)
                }
            } else {
                Stepper("Variations · \(count)", value: $count, in: 1...4).disabled(busy)
                Button { generate() } label: {
                    Label(source == nil ? "Generate" : "Apply edit", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || chat.isBusy || models.isEmpty || missingEncoder ||
                          prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if chat.isBusy { Text("Finish the chat reply first.").font(.caption) }
            }
            if let message { Text(message).foregroundStyle(.red).font(.footnote) }
        } footer: {
            Text("Previews stay in memory until the next successful render or you clear the session. Save favourites before continuing.")
        }
    }

    @ViewBuilder
    private var results: some View {
        if variants.indices.contains(current) {
            let variant = variants[current]
            Section {
                Image(uiImage: comparing ? (original ?? variant.image) : variant.image)
                    .resizable().scaledToFit().listRowInsets(EdgeInsets())
                if variants.count > 1 {
                    Picker("Variation", selection: $current) {
                        ForEach(variants.indices, id: \.self) { index in
                            Text("\(index + 1)").tag(index)
                        }
                    }.pickerStyle(.segmented)
                }
                if original != nil {
                    Toggle("Show original", isOn: $comparing)
                }
                Button("Use seed \(String(variant.seed))") {
                    seedText = String(variant.seed)
                    randomSeed = false
                }.disabled(busy)
                HStack {
                    Button { replaceSource(variant.image) } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    Spacer()
                    if let saved = variant.saved, gallery.items.contains(saved) {
                        ShareLink(item: saved.url) { Label("Share", systemImage: "square.and.arrow.up") }
                    } else {
                        Button { save(variant) } label: {
                            Label(saving ? "Saving…" : "Save", systemImage: "lock.fill")
                        }
                    }
                    Spacer()
                    ExportPhoto(image: variant.image).id(variant.id)
                }
                .buttonStyle(.borderless)
                .disabled(busy || comparing)
                if let saved = variant.saved, gallery.items.contains(saved) {
                    Label("Saved to gallery", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(comparing ? "Original" : "Preview \(current + 1) of \(variants.count)")
            }
        }
    }

    private var options: some View {
        Section("Render settings") {
            HStack {
                Button("Draft") { steps = 10 }
                Spacer()
                Button("Balanced") { steps = 20 }
                Spacer()
                Button("Detail") { steps = 32 }
            }.buttonStyle(.bordered)
            VStack(alignment: .leading) {
                Text("Steps · \(Int(steps))")
                Slider(value: $steps, in: 4...50, step: 1)
            }
            VStack(alignment: .leading) {
                Text("Prompt strength · \(guidance, specifier: "%.1f")")
                Slider(value: $guidance, in: 1...15, step: 0.5)
            }
            Toggle("Random starting seed", isOn: $randomSeed)
            if !randomSeed {
                TextField("Starting seed", text: $seedText).keyboardType(.numberPad).focused($typing)
                Text("Each variation increments the seed by one.").font(.caption)
            }
        }
    }

    private func replaceSource(_ image: UIImage?) {
        source = image
        picker = nil
        strokes = []
        message = nil
        comparing = false
        if image != nil, selected?.supportsEditing != true,
           let compatible = models.first(where: { $0.supportsEditing }) {
            settings.imageModelID = compatible.id
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) {
        importing = true
        Task {
            defer { importing = false; picker = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self)
                else { throw ImageEngineError.editFailed }
                let image = try await Task.detached(priority: .userInitiated) {
                    try EditInput.decode(data)
                }.value
                replaceSource(image)
            } catch {
                message = "Couldn’t read the image. Choose a photo stored on this iPhone."
            }
        }
    }

    private func save(_ variant: Variation) {
        saving = true
        Task {
            defer { saving = false }
            do {
                let item = try await gallery.add(variant.image)
                if let index = variants.firstIndex(where: { $0.id == variant.id }) {
                    variants[index].saved = item
                }
                message = nil
            } catch {
                message = "Couldn’t save to the gallery. Check available storage."
            }
        }
    }

    private func generate() {
        typing = false
        guard let model = selected, !busy else { return }
        guard let seed = randomSeed ? UInt32.random(in: .min ... .max) : UInt32(seedText) else {
            message = "Enter a seed from 0 to 4294967295."
            return
        }
        message = nil
        let request = ImageRequest(
            prompt: finish.apply(to: prompt), negativePrompt: negative, steps: Int(steps),
            guidance: Float(guidance), seed: seed, source: source, strength: Float(strength),
            mask: source.flatMap { BrushStroke.mask(strokes, size: $0.size) }, feather: feather)
        Task {
            guard !busy, !chat.isBusy else { return }
            if chat.loadedModelID != nil { chat.unload() }
            var first = true
            do {
                try await engine.render(request, count: count, model: model, settings: settings) { image, seed in
                    if first {
                        variants = []
                        original = request.source
                        first = false
                    }
                    variants.append(Variation(image: image, seed: seed))
                    current = variants.count - 1
                    comparing = false
                }
            } catch ImageEngineError.cancelled {
                // Completed variations remain available.
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
