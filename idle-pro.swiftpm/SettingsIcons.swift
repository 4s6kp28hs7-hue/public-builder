import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Settings › Icons
// All the icons at once, the icons of the folders, and every type of file with its own choice
// (the store and the drawings are in FileIcons.swift).

// The icons of every type: Default, Original, Classic
struct IconPackPicker: View {
    @ObservedObject private var settings = SettingsStore.shared
    private let packs: [FileIconStyle] = [.standard, .original, .classic]
    private let samples = ["python", "c", "cpp", "html", "javascript", "java", "json", "markdown"]
    private let columns = [GridItem(.adaptive(minimum: 190), spacing: 12)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(packs, id: \.self) { p in tile(p) }
        }
    }

    private func detail(_ p: FileIconStyle) -> String {
        switch p {
        case .original: return "The logos of the languages; the default where there isn't one"
        case .classic: return "One color, like in the first versions"
        default: return "Clear at every size"
        }
    }

    private func tile(_ p: FileIconStyle) -> some View {
        let on = settings.fileIcons.packStyle == p
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button { FileIcons.choosePack(p) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) { ForEach(samples, id: \.self) { s in sample(s, p) } }
                HStack(spacing: 4) {
                    if on { Codicon(.check, size: 12, color: VS.accent) }
                    Text(p.title).font(.system(size: 13)).foregroundStyle(on ? VS.tabActiveFg : VS.fg)
                }
                Text(detail(p)).font(.system(size: 11)).foregroundStyle(VS.descFg)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background(VS.editor, in: shape)
            .overlay(shape.stroke(on ? VS.accent : VS.widgetBorder, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("settings.icons.pack." + p.rawValue, "All the file icons: " + p.title, role: "option", selected: on) {
            FileIcons.choosePack(p)
        }
    }

    private func sample(_ id: String, _ p: FileIconStyle) -> some View {
        let t = FileIcons.entry(id)
        return FileIconDrawing(type: t, style: t.styles.contains(p) ? p : .standard, size: 16)
    }
}

// The color of the folders: the accent color, a preset, or any color
struct FolderColorRow: View {
    @ObservedObject private var settings = SettingsStore.shared
    // the blue of a desktop, then the colors of the accent
    private let presets: [AccentPreset] =
        [AccentPreset(name: "Sky", hex: 0x3FA9F5), AccentPreset(name: "Gray", hex: 0x8E9196)] + AccentPreset.all

    private var color: UInt32? { settings.fileIcons.folderColor }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 38, maximum: 38), spacing: 10)], alignment: .leading, spacing: 10) {
            choice("Theme", nil)
            ForEach(presets) { p in choice(p.name, p.hex) }
            wheel
        }
    }

    private func choice(_ name: String, _ hex: UInt32?) -> some View {
        let on = color == hex
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button { settings.fileIcons.folderColor = hex } label: {
            FolderIcon(color: hex ?? settings.accentHex, size: 26)
                .overlay(alignment: .bottomTrailing) {
                    if hex == nil { Codicon(.symbolColor, size: 12, color: Color.white) }
                }
                .frame(width: 38, height: 34)
                .background(on ? VS.listInactiveSel : Color.clear, in: shape)
                .overlay(shape.stroke(on ? VS.accent : Color.clear, lineWidth: 2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hex == nil ? "The accent color of the theme" : name)
        .accessibilityLabel(name)
        .agentControl("settings.icons.folderColor:" + name,
                      hex == nil ? "Folders in the accent color of the theme" : "Folder color " + name,
                      role: "option", selected: on) { settings.fileIcons.folderColor = hex }
    }

    private var wheel: some View {
        let now = color ?? settings.accentHex
        let other: Bool = color != nil && !presets.contains { $0.hex == now }
        return ColorPicker("Folder color", selection: Binding<Color>(
            get: { Color(hex: now) },
            set: { settings.fileIcons.folderColor = $0.hexValue }), supportsOpacity: false)
            .labelsHidden()
            .frame(width: 38, height: 34)
            .overlay(Circle().stroke(VS.accent, lineWidth: other ? 2 : 0).frame(width: 33, height: 33))
            .accessibilityLabel("Another color")
            .agentField("settings.icons.folderHex", "Color of the folders: a hex code like #3794FF (type with replace true)",
                        text: Binding(get: { Hex.string(now) },
                                      set: { if let v = Hex.parse($0) { settings.fileIcons.folderColor = v } }))
    }
}

// The types of a category, as small tiles: a tap opens the choice
struct FileIconGrid: View {
    let types: [FileIconType]
    let onPick: (FileIconType) -> Void
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 172), spacing: 8)], spacing: 8) {
            ForEach(types) { t in tile(t) }
        }
    }

    private func tile(_ t: FileIconType) -> some View {
        let changed = settings.fileIcons.types[t.id] != nil
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button { onPick(t) } label: {
            HStack(spacing: 10) {
                FileIconCurrent(type: t, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.name).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                    Text(t.files).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                }
                Spacer(minLength: 0)
                if changed { Circle().fill(VS.accent).frame(width: 6, height: 6) }
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background(VS.editor, in: shape)
            .overlay(shape.stroke(VS.widgetBorder, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("settings.icon:" + t.id, "Icon of \(t.name) (\(t.files))", value: FileIconCurrent.name(t)) { onPick(t) }
    }
}

// The icon a type has now
struct FileIconCurrent: View {
    let type: FileIconType
    let size: CGFloat
    @ObservedObject private var settings = SettingsStore.shared

    static func name(_ t: FileIconType) -> String {
        let p = SettingsStore.shared.fileIcons
        return p.image(of: t) != nil ? "Your picture" : p.style(of: t).title
    }

    var body: some View {
        if let n = settings.fileIcons.image(of: type), let i = FileIcons.userPicture(n) {
            FileIconPicture(image: i, size: size)
        } else {
            FileIconDrawing(type: type, style: settings.fileIcons.style(of: type), size: size)
        }
    }
}

// The choice for one type: its icons, the user's picture, back to the one of the pack
struct FileIconCard: View {
    let type: FileIconType
    let onClose: () -> Void
    @ObservedObject private var settings = SettingsStore.shared
    @State private var files = false
    @State private var photos = false
    @State private var photo: PhotosPickerItem?
    @State private var loading = false
    @State private var problem: String?

    private var prefs: FileIconPrefs { settings.fileIcons }
    private var picture: UIImage? { prefs.images[type.id].flatMap { FileIcons.userPicture($0) } }
    private var pictureInUse: Bool { prefs.image(of: type) != nil && picture != nil }

    var body: some View {
        ZStack {
            // agent: skip the same as Done
            Color.black.opacity(0.45).contentShape(Rectangle()).onTapGesture(perform: onClose)
            card
        }
        .agentWindow("settings.iconChoice", "Icon of " + type.name, onClose: onClose)
        .sheet(isPresented: $files) {
            PictureFilePicker { url in
                files = false
                load { try? Data(contentsOf: url) }
            }
        }
        .photosPicker(isPresented: $photos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            load { try? await item.loadTransferable(type: Data.self) }
        }
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            title
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 110), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(type.styles, id: \.self) { s in styleTile(s) }
                pictureTile
            }
            importRow
            if let m = problem { Text(m).font(.system(size: 12)).foregroundStyle(VS.errorFg) }
            bottomRow
        }
        .padding(18)
        .frame(maxWidth: 480)
        .background(VS.widget, in: shape)
        .overlay(shape.stroke(VS.widgetBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.45), radius: 18, y: 6)
        .padding(16)
    }

    private var title: some View {
        HStack(spacing: 8) {
            FileIconCurrent(type: type, size: 16)
            Text(type.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
            Text(type.files).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private func styleTile(_ s: FileIconStyle) -> some View {
        let on = !pictureInUse && prefs.style(of: type) == s
        let pick: () -> Void = { problem = nil; FileIcons.choose(s, for: type) }
        return Button(action: pick) {
            tile(s.title, on) { FileIconDrawing(type: type, style: s, size: 40) }
        }
        .buttonStyle(.plain)
        .agentControl("settings.iconChoice." + s.rawValue, "\(type.name): \(s.title) icon", role: "option", selected: on, action: pick)
    }

    @ViewBuilder private var pictureTile: some View {
        if let i = picture {
            let pick: () -> Void = { problem = nil; FileIcons.usePicture(for: type) }
            Button(action: pick) {
                tile("Yours", pictureInUse) { FileIconPicture(image: i, size: 40) }
            }
            .buttonStyle(.plain)
            .agentControl("settings.iconChoice.custom", "\(type.name): the picture of the user", role: "option",
                          selected: pictureInUse, action: pick)
        }
    }

    private func tile<Icon: View>(_ name: String, _ on: Bool, @ViewBuilder _ icon: () -> Icon) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return VStack(spacing: 8) {
            icon()
            Text(name).font(.system(size: 12)).foregroundStyle(on ? VS.tabActiveFg : VS.descFg)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 86)
        .background(VS.editor, in: shape)
        .overlay(shape.stroke(on ? VS.accent : VS.widgetBorder, lineWidth: on ? 2 : 1))
        .contentShape(Rectangle())
    }

    private var importRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your own picture: PNG, JPEG, HEIC… of any size. It's fitted into a square and keeps its transparency.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SettingsButton(title: "From Files…", id: "settings.iconChoice.files",
                               label: "Choose a picture from Files (the user picks it)", enabled: !loading) { files = true }
                SettingsButton(title: "From Photos…", id: "settings.iconChoice.photos",
                               label: "Choose a picture from Photos (the user picks it)", enabled: !loading) { photos = true }
                if picture != nil {
                    SettingsButton(title: "Remove", id: "settings.iconChoice.remove", label: "Delete the picture of the user for \(type.name)",
                                   secondary: true, sensitive: true) { FileIcons.removePicture(of: type) }
                }
                if loading { ProgressView().controlSize(.small) }
            }
        }
    }

    private var bottomRow: some View {
        HStack(spacing: 8) {
            SettingsButton(title: "Reset", id: "settings.iconChoice.reset", label: "\(type.name): the same icons as all the others",
                           secondary: true, enabled: prefs.types[type.id] != nil) {
                problem = nil
                settings.fileIcons.types[type.id] = nil
            }
            Spacer(minLength: 0)
            SettingsButton(title: "Done", id: "settings.iconChoice.done", action: onClose)
        }
    }

    private func load(_ read: @escaping () async -> Data?) {
        loading = true
        problem = nil
        let t = type
        Task { @MainActor in
            var ok = false
            if let d = await read() { ok = await FileIcons.setPicture(d, for: t) }
            loading = false
            if !ok { problem = "This file couldn't be read as a picture. Try a PNG or a JPEG." }
        }
    }
}

// Files, only pictures (a copy: also from iCloud Drive)
struct PictureFilePicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        p.allowsMultipleSelection = false
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(_ f: @escaping (URL) -> Void) { onPick = f }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPick(u) }
        }
    }
}
