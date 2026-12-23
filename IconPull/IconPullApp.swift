import SwiftUI
import UniformTypeIdentifiers

@main
struct IconPullApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var result: ExtractionResult?
    @Published var error: String?
    @Published var isWorking = false

    func open(_ url: URL) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            do {
                result = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try IconExtractor.extract(ipa: url, into: .documentsDirectory)
                }.value
            } catch {
                self.error = error.localizedDescription
            }
            isWorking = false
        }
    }
}

struct ContentView: View {
    @StateObject private var model = Model()
    @State private var picking = false

    var body: some View {
        NavigationStack {
            Group {
                if let result = model.result {
                    IconGrid(result: result)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "app.dashed").font(.system(size: 64)).foregroundStyle(.tint)
                        Text("Choose an IPA").font(.title2.bold())
                        Text("Every icon inside is saved as a PNG in\nFiles › On My iPhone › IconPull.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }
                    .padding()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(model.result?.appName ?? "IconPull")
            .safeAreaInset(edge: .bottom) {
                Button { picking = true } label: {
                    Group {
                        if model.isWorking { ProgressView() } else { Text("Open IPA").bold() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isWorking)
                .padding()
            }
        }
        // `.data` rather than an IPA type: other apps can redeclare .ipa and grey it out.
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { picked in
            switch picked {
            case .success(let url): model.open(url)
            case .failure(let error): model.error = error.localizedDescription
            }
        }
        .onOpenURL { model.open($0) }
        .alert("Couldn't extract icons", isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.error ?? "")
        }
    }
}

struct IconGrid: View {
    let result: ExtractionResult

    var body: some View {
        ScrollView {
            Text("Saved \(result.icons.count) to On My iPhone › IconPull › \(result.folder.lastPathComponent)")
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 16)], spacing: 20) {
                ForEach(result.icons) { icon in
                    ShareLink(item: icon.url) {
                        VStack(spacing: 4) {
                            Thumbnail(url: icon.url)
                            Text(icon.label).font(.caption).lineLimit(1)
                            Text(verbatim: "\(icon.width)×\(icon.height)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .id(result.icons.first?.id)
    }
}

private struct Thumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(.quaternary)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFit() } }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .frame(width: 92, height: 92)
            .task {
                image = await UIImage(contentsOfFile: url.path)?
                    .byPreparingThumbnail(ofSize: CGSize(width: 276, height: 276))
            }
    }
}
