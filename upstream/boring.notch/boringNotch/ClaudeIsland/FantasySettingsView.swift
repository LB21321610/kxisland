//
//  FantasySettingsView.swift
//  boringNotch
//
//  kxisland: Settings > Scores > ESPN Fantasy: signing in and out, and which
//  league the Fantasy page shows.
//

import SwiftUI

struct FantasySettingsSection: View {
    @ObservedObject private var account = FantasyAccount.shared
    @ObservedObject private var model = FantasyModel.shared
    @State private var confirmSignOut = false
    @State private var link = ""
    @State private var linkProblem: String?
    @State private var isAdding = false

    var body: some View {
        SettingsSection("ESPN Fantasy", info: "You type your password on ESPN's own page, shown in a window of this app. kxisland does not read or keep what you type there. When you are signed in, ESPN hands back a session; kxisland keeps it in this Mac's Keychain and sends it only to ESPN.") {
            SettingsRow("ESPN Fantasy account", detail: "Basketball leagues only, private ones included.") { accountControl }
            if account.needsKeychainAccess {
                SettingsNote("There is a saved sign-in, but the Keychain did not let kxisland read it. Click Sign in… to try again.")
            }
            if account.couldNotSave {
                SettingsNote("The sign-in could not be saved in the Keychain. It lasts until kxisland quits.", tint: .orange)
            }
            if account.couldNotDelete {
                SettingsNote("You are signed out, but the saved sign-in could not be removed from the Keychain. Delete “\(FantasyKeychain.label)” in Keychain Access, or it will be used again the next time kxisland starts.", tint: .orange)
            }
            if account.state == .signedIn {
                SettingsRow("Fantasy league", title: Text("Fantasy league"), detail: leagueDetail) { leagueControl }
                SettingsRow("Add a league by link", title: Text("Add a league by link"), detail: linkDetail) { linkControl }
            }
            SettingsNote("Read only: kxisland never changes anything in a league. Your sign-in is kept in this Mac's Keychain and sent only to ESPN. This is not an official ESPN service and may stop working.")
        }
        .onAppear { account.start() }
        .confirmationDialog("Sign out of ESPN Fantasy?", isPresented: $confirmSignOut) {
            Button("Sign out", role: .destructive) { account.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Signing in again takes your ESPN password. Leagues you added by link are forgotten too.")
        }
    }

    // MARK: - Account

    private var accountControl: some View {
        HStack(spacing: 10) {
            if account.isSigningIn {
                Text("Signing in…").foregroundStyle(.secondary)
                Button("Show window") { account.signIn() }
            } else {
                switch account.state {
                case .unknown:
                    ProgressView().controlSize(.small)
                case .signedOut:
                    Button("Sign in…") { account.signIn() }
                case .signedIn:
                    Text("Signed in").foregroundStyle(.secondary)
                    Button("Sign out") { confirmSignOut = true }
                }
            }
        }
        .font(.system(size: 12))
    }

    // MARK: - Leagues

    private var leagueDetail: Text? {
        switch account.leagueList {
        case .failed: return Text("ESPN's list of your leagues could not be read.")
        case .loaded where account.leagues.isEmpty: return Text("ESPN lists no basketball league for this account. You can add one by its link.")
        default: return nil
        }
    }

    private var leagueControl: some View {
        HStack(spacing: 10) {
            if !account.leagues.isEmpty {
                SettingsMenu(label: "Fantasy league", selection: Binding(
                    get: { account.selected?.id },
                    set: { id in account.leagues.first { $0.id == id }.map(account.select) }
                )) {
                    if account.selected == nil { Text("Choose a league").tag(String?.none) }
                    ForEach(account.leagues) { league in
                        Text(verbatim: name(league)).tag(Optional(league.id))
                    }
                }
            }
            switch account.leagueList {
            case .loading: ProgressView().controlSize(.small)
            case .failed: Button("Try again") { account.reloadLeagues() }
            case .idle, .loaded: Button("Refresh") { account.reloadLeagues() }
            }
        }
    }

    /// A league added by link has no name until its page has been read.
    private func name(_ league: FantasyLeagueRef) -> String {
        if !league.name.isEmpty { return league.name }
        if let board = model.board, board.leagueID == league.leagueID, board.season == league.season, !board.name.isEmpty { return board.name }
        return String(localized: "League \(String(league.leagueID))")
    }

    private var linkDetail: Text {
        linkProblem.map { Text(verbatim: $0).foregroundColor(.orange) }
            ?? Text("For a league missing from the list. Its number works too.")
    }

    private var linkControl: some View {
        HStack(spacing: 8) {
            TextField("League link", text: $link, prompt: Text(verbatim: "fantasy.espn.com/basketball/…"))
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .onSubmit(add)
                .onChange(of: link) { linkProblem = nil }
            if isAdding {
                ProgressView().controlSize(.small)
            } else {
                Button("Add", action: add)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func add() {
        let asked = link
        guard !isAdding, !asked.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isAdding = true
        Task {
            let failure = await account.add(link: asked)
            isAdding = false
            // Another one was typed meanwhile: this answer is not about it.
            guard link == asked else { return }
            switch failure {
            case nil: link = ""
            case .notALink: linkProblem = String(localized: "That is not a link to an ESPN basketball league.")
            case .unread(.refused): linkProblem = FantasyFailure.refused
            case .unread(.notFound): linkProblem = String(localized: "This league was not found on ESPN")
            case .unread: linkProblem = String(localized: "Can't read the league right now")
            }
        }
    }
}
