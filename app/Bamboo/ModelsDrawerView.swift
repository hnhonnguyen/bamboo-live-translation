import SwiftUI

struct ModelsDrawerView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var showAllPacks = StateBox(false)

    private var activeMt: String { model.settings.mt_model ?? "Hy-MT2-1.8B-Q4_K_M.gguf" }
    private let ttsTotal = 24 * 2 + 7

    var body: some View {
        DrawerContainer(
            width: 540,
            title: "Models",
            subtitle: "Lưu cục bộ tại \(model.status?.root ?? "")",
            onClose: { model.drawer = nil },
            trailing: {
                Button {
                    model.refreshStatus()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Palette.ink3)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Kiểm tra lại")
            }
        ) {
            VStack(alignment: .leading, spacing: 22) {
                essentialsBox
                mtSection
                asrSection
                ttsSection
            }
        }
    }

    // MARK: - Essentials

    private var essentialsBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.bulk.active {
                Text("Đang tải gói thiết yếu… \(model.bulk.done)/\(model.bulk.total)\(model.bulk.failed > 0 ? " · \(model.bulk.failed) lỗi" : "")")
                    .font(uiFont(14, .semibold))
                    .foregroundColor(Palette.ink)
                ProgressBarView(progress: model.bulk.total > 0 ? Double(model.bulk.done) / Double(model.bulk.total) : 0, height: 6)
                Text("Tệp hiện tại: \(model.bulk.currentId ?? "…")")
                    .font(uiFont(12))
                    .foregroundColor(Palette.ink2)
                    .lineLimit(1)
                MiniButton(title: "Dừng sau tệp này", action: { model.cancelBulk() })
                    .padding(.top, 2)
            } else if model.missingEssential.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                    Text("Gói thiết yếu đã sẵn sàng").font(uiFont(14, .semibold))
                }
                .foregroundColor(Palette.greenDeep)
                Text("Hy-MT2 1.8B Q4 · TinyASR (vi, en) · VietTiny-TTS 24 giọng")
                    .font(uiFont(12))
                    .foregroundColor(Palette.ink2)
            } else {
                Text("\(model.missingEssential.count) tệp còn thiếu cho trải nghiệm đầy đủ")
                    .font(uiFont(14, .semibold))
                    .foregroundColor(Palette.ink)
                Text("Hy-MT2 1.8B Q4 (~1.08 GB) · TinyASR vi + en (~70 MB) · VietTiny-TTS + 24 giọng")
                    .font(uiFont(12))
                    .lineSpacing(2)
                    .foregroundColor(Palette.ink2)
                Button {
                    model.downloadMany(model.missingEssential)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.down.circle").font(.system(size: 13, weight: .semibold))
                        Text("Tải gói thiết yếu").font(uiFont(13.5, .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(LinearGradient(colors: [Color(hex: 0x238A58), Color(hex: 0x1C7350)], startPoint: .top, endPoint: .bottom))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(essentialsBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(essentialsBorder, lineWidth: 1))
    }

    private var essentialsBackground: LinearGradient {
        if model.bulk.active {
            return LinearGradient(colors: [Color(hex: 0xF0F8EF), Color(hex: 0xE9F4EA)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        if model.missingEssential.isEmpty {
            return LinearGradient(colors: [Color(hex: 0xEEF8ED), Color(hex: 0xE6F3E8)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [Color(hex: 0xFDF6E6), Color(hex: 0xFBF3DF)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var essentialsBorder: Color {
        model.bulk.active || model.missingEssential.isEmpty ? Color(hex: 0xC9E2CC) : Palette.amberBorder
    }

    // MARK: - MT

    private var mtSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            DrawerSectionTitle(title: "Dịch", detail: "Hy-MT2 · llama.cpp Metal")
            ForEach(model.status?.mt ?? []) { file in
                ModelFileRow(
                    file: file,
                    dl: model.downloads[file.id],
                    active: file.installed && file.filename == activeMt,
                    onUse: { model.selectMtModel(file.filename) },
                    onDownload: { model.startDownload(file.id) },
                    onCancel: { model.cancelDownload(file.id) }
                )
            }
            Text("Bạn có thể thả thêm tệp .gguf của Hy-MT2 vào thư mục mt/; app sẽ dùng nếu là model mặc định hoặc được chọn.")
                .font(uiFont(11.5))
                .lineSpacing(2.5)
                .foregroundColor(Palette.ink3)
                .padding(.top, 2)
        }
    }

    // MARK: - ASR

    private var sortedPacks: [AsrPack] {
        let auto = model.settings.source_lang == "auto"
        let srcPack = model.lang(model.settings.source_lang)?.asr_pack
        let tgtPack = model.lang(model.settings.target_lang)?.asr_pack
        return model.packs.sorted { a, b in
            func score(_ p: AsrPack) -> Int {
                let installed = model.packInstalled(p.id) ? 0 : 2
                let usedAuto = auto && model.packInstalled(p.id) && model.supportsAuto(p) ? -2 : 0
                let used = auto ? usedAuto : (p.id == srcPack ? -2 : (p.id == tgtPack ? -1 : 0))
                return installed + used
            }
            let sa = score(a)
            let sb = score(b)
            if sa != sb { return sa < sb }
            return a.id < b.id
        }
    }

    private var asrSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            DrawerSectionTitle(title: "Nhận dạng giọng nói", detail: "TinyASR · Telegram · Apache 2.0")
            ForEach(model.status?.asr_common ?? []) { file in
                ModelFileRow(
                    file: file,
                    dl: model.downloads[file.id],
                    onDownload: { model.startDownload(file.id) },
                    onCancel: { model.cancelDownload(file.id) }
                )
            }
            VStack(spacing: 4) {
                ForEach(visiblePacks) { pack in
                    PackRowView(pack: pack, label: packLabel(pack))
                }
            }
            .padding(.top, 4)

            Button {
                showAllPacks.value.toggle()
            } label: {
                Text(showAllPacks.value ? "Thu gọn danh sách gói" : "Hiện tất cả \(model.packs.count) gói ngôn ngữ")
                    .font(uiFont(12.5, .semibold))
                    .foregroundColor(Palette.ink3)
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
    }

    private var visiblePacks: [AsrPack] {
        let all = sortedPacks
        return showAllPacks.value ? all : Array(all.prefix(8))
    }

    private func packLabel(_ pack: AsrPack) -> String {
        pack.langs.map { model.lang($0)?.native ?? $0 }.joined(separator: ", ")
    }

    // MARK: - TTS

    private var ttsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            DrawerSectionTitle(title: "Giọng đọc", detail: "VietTiny-TTS · ONNX · Apache 2.0")
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("VietTiny-TTS · 24 giọng (vi + en)")
                            .font(uiFont(13.5, .semibold))
                            .foregroundColor(Palette.ink)
                        if model.missingTts.isEmpty && model.ttsInstalled {
                            BadgeOn(text: "Đã cài")
                        }
                    }
                    if model.missingTts.isEmpty && model.ttsInstalled {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold))
                            Text("Đủ \(ttsTotal) tệp model + giọng")
                        }
                        .font(uiFont(12))
                        .foregroundColor(Palette.green)
                    } else {
                        Text("Còn thiếu \(model.missingTts.count)/\(ttsTotal) tệp (~15 MB)")
                            .font(uiFont(12))
                            .foregroundColor(Palette.ink3)
                    }
                }
                Spacer(minLength: 8)
                if model.missingTts.isEmpty && model.ttsInstalled {
                    OkBadge()
                } else {
                    MiniButton(title: "Tải", systemImage: "arrow.down", kind: .primary) {
                        model.downloadMany(model.missingTts)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))

            Text("Ngôn ngữ đích khác tiếng Việt / tiếng Anh sẽ đọc bằng giọng hệ thống macOS (say) nếu máy đã cài giọng đó; nếu chưa có, bản dịch vẫn hiển thị đầy đủ.")
                .font(uiFont(11.5))
                .lineSpacing(2.5)
                .foregroundColor(Palette.ink3)
                .padding(.top, 2)
        }
    }
}

// MARK: - Rows

struct BadgeOn: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(uiFont(10, .bold))
            .tracking(0.6)
            .foregroundColor(Palette.greenDeep)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Palette.greenSoft)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

struct OkBadge: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(Palette.green)
            .frame(width: 28, height: 28)
            .background(Palette.greenSoft)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct ModelFileRow: View {
    let file: ModelFile
    let dl: DownloadProgress?
    var active: Bool = false
    var onUse: (() -> Void)? = nil
    let onDownload: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let busy = dl?.state == "downloading"
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(file.label)
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    if active { BadgeOn(text: "Đang dùng") }
                }
                statusLine(busy: busy)
                if busy {
                    ProgressBarView(progress: progress(of: dl))
                        .padding(.top, 4)
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                if file.installed {
                    if let onUse {
                        if !active {
                            MiniButton(title: "Dùng", action: onUse)
                        }
                    } else {
                        OkBadge()
                    }
                } else if busy {
                    MiniButton(title: "Huỷ", action: onCancel)
                } else {
                    MiniButton(title: "Tải", systemImage: "arrow.down", kind: .primary, action: onDownload)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(active ? Color(hex: 0xF7FCF7) : Palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(active ? Color(hex: 0xB9DCC2) : Palette.line, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func statusLine(busy: Bool) -> some View {
        if file.installed && !busy {
            HStack(spacing: 4) {
                Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold))
                Text("Đã cài · \(formatMB(file.size_mb))")
            }
            .font(uiFont(12))
            .foregroundColor(Palette.green)
        } else if busy, let dl {
            Text("\(String(format: "%.0f", dl.received_mb)) / \(dl.total_mb > 0 ? formatMB(dl.total_mb) : "?")\(progress(of: dl).map { " · \(Int($0 * 100))%" } ?? "")")
                .font(uiFont(12))
                .monospacedDigit()
                .foregroundColor(Palette.ink3)
        } else if dl?.state == "error" {
            Text(dl?.error ?? "Tải lỗi")
                .font(uiFont(12))
                .foregroundColor(Palette.red)
                .lineLimit(2)
        } else {
            Text("~\(formatMB(file.expected_mb))")
                .font(uiFont(12))
                .foregroundColor(Palette.ink3)
        }
    }

    private func progress(of dl: DownloadProgress?) -> Double? {
        guard let dl, dl.total_mb > 0 else { return nil }
        return min(1, max(0, dl.received_mb / dl.total_mb))
    }
}

struct PackRowView: View {
    @EnvironmentObject var model: AppModel
    let pack: AsrPack
    let label: String

    var body: some View {
        let id = "asr-pack-\(pack.id)"
        let installed = model.packInstalled(pack.id)
        let dl = model.downloads[id]
        let busy = dl?.state == "downloading"
        let usedAuto = model.settings.source_lang == "auto" && installed && model.supportsAuto(pack)
        let usedNow = usedAuto || pack.id == model.lang(model.settings.source_lang)?.asr_pack || pack.id == model.lang(model.settings.target_lang)?.asr_pack
        let pct: Double? = {
            guard let dl, dl.total_mb > 0 else { return nil }
            return min(1, max(0, dl.received_mb / dl.total_mb))
        }()

        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(label)
                        .font(uiFont(13, .semibold))
                        .foregroundColor(installed ? Palette.ink2 : Palette.ink)
                        .lineLimit(1)
                    Text(pack.id)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Palette.ink4)
                        .lineLimit(1)
                }
                if installed && !busy {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                        Text("Đã cài")
                    }
                    .font(uiFont(11.5))
                    .foregroundColor(Palette.green)
                } else if busy, let dl {
                    Text("\(String(format: "%.0f", dl.received_mb)) / \(formatMB(dl.total_mb > 0 ? dl.total_mb : Double(pack.size_mb)))")
                        .font(uiFont(11.5))
                        .monospacedDigit()
                        .foregroundColor(Palette.ink3)
                } else if dl?.state == "error" {
                    Text(dl?.error ?? "Tải lỗi").font(uiFont(11.5)).foregroundColor(Palette.red).lineLimit(1)
                } else {
                    Text("~\(pack.size_mb) MB").font(uiFont(11.5)).foregroundColor(Palette.ink3)
                }
                if busy {
                    ProgressBarView(progress: pct).padding(.top, 3)
                }
            }
            Spacer(minLength: 6)
            if installed && !busy {
                OkBadge()
            } else if busy {
                MiniButton(title: "Huỷ", action: { model.cancelDownload(id) })
            } else {
                MiniButton(title: "Tải", systemImage: "arrow.down", kind: .primary, action: { model.startDownload(id) })
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(usedNow ? Color(hex: 0xF6FBF6) : Color.white.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(usedNow ? Color(hex: 0xC2DFC9) : Palette.line, lineWidth: 1)
        )
    }
}
