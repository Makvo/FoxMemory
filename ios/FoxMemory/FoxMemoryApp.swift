import SwiftUI

@main
struct FoxMemoryApp: App {
    @StateObject private var db = DatabaseManager()
    @StateObject private var vault = VaultManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("foxmemory.theme.preset") private var themePresetId: String = "system"
    @AppStorage("foxmemory.accentHex") private var accentHex: String = "#007AFF"

    var body: some Scene {
        WindowGroup {
            Group {
                if vault.isVaultConfigured && !vault.isUnlocked {
                    LockScreenView()
                        .environmentObject(vault)
                        .environmentObject(db)
                } else {
                    ContentView()
                        .environmentObject(db)
                        .environmentObject(vault)
                }
            }
            .tint(ThemePalette.accentColor(for: accentHex))
            .preferredColorScheme(ThemePalette.preferredColorScheme(for: themePresetId))
            .onChange(of: vault.isUnlocked) { unlocked in
                if unlocked {
                    db.reloadDatabase()
                } else {
                    db.closeDatabase()
                    VaultManager.wipeTempDecryptedFiles()
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .background && !vault.isEncrypting {
                    db.closeHandleOnly()
                    VaultManager.wipeTempDecryptedFiles()
                } else if phase == .active && vault.isUnlocked && !vault.isEncrypting {
                    if !db.isLoaded {
                        db.reloadDatabase()
                    }
                }
            }
            .onAppear {
                VaultManager.wipeTempDecryptedFiles()
                if vault.isUnlocked {
                    db.reloadDatabase()
                }
            }
        }
    }
}
