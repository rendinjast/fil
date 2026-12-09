import AppKit
import FilCore
import SwiftUI

struct SettingsView: View {
    let account: AccountSession

    @AppStorage(SettingsKeys.popoverSize) private var popoverSize = PopoverSize.regular.rawValue
    @AppStorage(SettingsKeys.showCoordinates) private var showCoordinates = true
    @AppStorage(SettingsKeys.boardTheme) private var boardThemeID = BoardThemes.fallback.id
    @AppStorage(SettingsKeys.pieceSet) private var pieceSetID = PieceSet.defaultSet.rawValue
    @AppStorage(SettingsKeys.autoNextPuzzle) private var autoNextPuzzle = true
    @AppStorage(SettingsKeys.boardSounds) private var boardSounds = true
    @AppStorage(SettingsKeys.soundStyle) private var soundStyle = SoundStyle.lichess.rawValue
    @AppStorage(SettingsKeys.autoPromote) private var autoPromote = true
    @AppStorage(SettingsKeys.promotionPiece) private var promotionPiece = PromotionPiece.queen.rawValue
    @AppStorage(SettingsKeys.keepOpenWhenClickingOutside) private var keepOpenWhenClickingOutside = false

    var body: some View {
        Form {
            Section("Lichess") {
                lichessAccount
            }

            Section("Board") {
                Picker("Popover size", selection: $popoverSize) {
                    ForEach(PopoverSize.allCases) { size in
                        Text(size.title).tag(size.rawValue)
                    }
                }

                Toggle("Show board coordinates", isOn: $showCoordinates)

                Toggle("Keep open when clicking outside", isOn: $keepOpenWhenClickingOutside)

                Picker("Board theme", selection: $boardThemeID) {
                    ForEach(BoardThemes.all) { theme in
                        Text(theme.title).tag(theme.id)
                    }
                }

                Picker("Pieces", selection: $pieceSetID) {
                    ForEach(PieceSet.allCases) { set in
                        Text(set.title).tag(set.rawValue)
                    }
                }
            }

            Section("Moves") {
                Toggle("Upgrade pawns without asking", isOn: $autoPromote)

                Picker("Upgrade to", selection: $promotionPiece) {
                    ForEach(PromotionPiece.allCases) { piece in
                        Text(piece.title).tag(piece.rawValue)
                    }
                }
                .disabled(!autoPromote)
            }

            Section("Puzzles") {
                Toggle("Next puzzle after solving", isOn: $autoNextPuzzle)
            }

            Section("Sound") {
                Toggle("Board sounds", isOn: $boardSounds)

                Picker("Sound set", selection: $soundStyle) {
                    ForEach(SoundStyle.allCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                .disabled(!boardSounds)
            }

            Section("About") {
                LabeledContent("Fil", value: appVersion)

                LabeledContent("Author") {
                    Link("rendinjast", destination: URL(string: "https://github.com/rendinjast")!)
                }

                LabeledContent("Source") {
                    Link("github.com/rendinjast/fil", destination: URL(string: "https://github.com/rendinjast/fil")!)
                }

                LabeledContent("License") {
                    Link("GNU General Public License v3.0", destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .padding()
        .task { await account.restore() }
    }

    /// The version shown under the app name in the About section.
    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        return "v\(version)"
    }

    @ViewBuilder
    private var lichessAccount: some View {
        switch account.state {
        case .disconnected:
            Button("Connect Lichess") { account.connect() }

        case .connecting:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Finish the login in your browser")
                Spacer()
                Button("Cancel") { account.cancel() }
            }

        case .connected(let profile):
            HStack {
                Label(profile.username, systemImage: "person.crop.circle")
                Spacer()
                Button("Disconnect") {
                    Task { await account.disconnect() }
                }
            }

        case .failed(let reason):
            VStack(alignment: .leading, spacing: 6) {
                Text(reason)
                    .foregroundStyle(.red)
                Button("Try again") { account.connect() }
            }
        }
    }
}

#Preview {
    SettingsView(account: AccountSession { _ in })
}
