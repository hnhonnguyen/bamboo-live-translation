import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // macOS occasionally restores the main window in a zoomed (full-screen) state that no
        // longer matches the saved 1320×860 frame; undo that at launch so the default layout fits.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
            let visible = (NSScreen.main?.visibleFrame) ?? .zero
            w.isMovableByWindowBackground = true
            let nearlyFull = w.frame.width > visible.width - 40 && w.frame.height > visible.height - 40
            if w.isZoomed || nearlyFull {
                let size = NSSize(width: 1320, height: 860)
                let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
                w.setFrame(NSRect(origin: origin, size: size), display: true)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct BambooApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Bamboo Live Translation", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.player)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1320, height: 860)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(L("Cài đặt…")) {
                    model.toggleDrawer(.settings)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu(L("Dịch")) {
                Button(L("Phiên mới")) {
                    model.newSession()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.liveActive || model.liveStarting)

                Button(model.liveActive ? L("Dừng mic") : L("Bắt đầu dịch trực tiếp")) {
                    model.toggleLive()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Button(L("Chọn tệp âm thanh…")) {
                    model.pickFile()
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(model.liveActive)

                Button(model.showHistory ? L("Ẩn lịch sử") : L("Hiện lịch sử")) {
                    model.toggleHistory()
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])

                Divider()

                Button(L("Quản lý model…")) {
                    model.toggleDrawer(.models)
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var dragOver = StateBox(false)

    var body: some View {
        let theme = model.theme
        ZStack {
            AppBackground(theme: theme)

            if !model.booted {
                SplashView()
            } else {
                VStack(spacing: 0) {
                    TopBarView()
                    HStack(alignment: .top, spacing: 16) {
                        StageBoardView()
                        if model.showHistory {
                            HistoryPanelView()
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 2)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            if let drawer = model.drawer {
                if drawer == .models {
                    ModelsDrawerView().zIndex(20)
                } else {
                    SettingsDrawerView().zIndex(20)
                }
            }

            ToastsView().zIndex(30)

            if dragOver.value && !model.liveActive && model.booted {
                DropOverlayView().zIndex(40)
            }
        }
        .frame(minWidth: 1180, minHeight: 720)
        .background(theme.isClear ? Color.clear : Palette.bg)
        .background(WindowThemeConfigurator(theme: theme).frame(width: 0, height: 0))
        .preferredColorScheme(theme.colorScheme)
        .onAppear { model.bootstrapIfNeeded() }
        .onDrop(of: [UTType.fileURL], isTargeted: $dragOver.value) { providers in
            model.handleDrop(providers: providers)
        }
        .onExitCommand {
            if model.drawer != nil {
                model.drawer = nil
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.drawer)
    }
}
