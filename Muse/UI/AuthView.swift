import SwiftUI

/// Sign-in: a card over the brand gradient. Google / Discord open in the default browser.
struct AuthView: View {
    @EnvironmentObject var store: Store
    @State private var login = ""
    @State private var password = ""
    @State private var busy = false
    @State private var waitingBrowser = false
    @State private var error: String?
    @State private var info: String?
    @State private var signupMode = false
    @StateObject private var oauth = OAuthFlow()

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.accent.opacity(0.55), Theme.bg, Theme.accent2.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Image("Logo").resizable().scaledToFit().frame(width: 76)
                Text("Muse").font(.system(size: 38, weight: .heavy)).foregroundColor(.white)
                Text(tr("Συνδέσου για να ακούσεις")).font(.headline).foregroundColor(Theme.muted)

                VStack(spacing: 10) {
                    TextField(tr("Email ή όνομα χρήστη"), text: $login)
                        .textContentType(.username)
                    SecureField(tr("Κωδικός"), text: $password)
                        .textContentType(.password)
                        .onSubmit(submit)
                }
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.25)))
                .padding(.top, 6)

                if let error {
                    Text(error).font(.callout).foregroundColor(Color(red: 1, green: 0.55, blue: 0.6)).multilineTextAlignment(.center)
                }
                if let info {
                    Text(info).font(.callout).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                }

                Button(action: submit) {
                    ZStack {
                        if busy && !waitingBrowser { ProgressView().controlSize(.small) } else { Text(tr("Σύνδεση")).font(.headline) }
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(Capsule().fill(Theme.gradient))
                    .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .keyboardShortcut(.defaultAction)
                .disabled(busy)

                HStack {
                    Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
                    Text(tr("ή")).font(.caption).foregroundColor(Theme.muted)
                    Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
                }

                oauthAssetButton("Prentzas ID", provider: "prentzas", asset: "PrentzasID")
                oauthButton("Google", provider: "google", systemImage: "g.circle.fill")
                oauthButton("Discord", provider: "discord", systemImage: "gamecontroller.fill")

                if waitingBrowser {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(tr("Ολοκλήρωσε τη σύνδεση στον browser που άνοιξε…")).font(.callout).foregroundColor(Theme.muted)
                        }
                        HStack(spacing: 14) {
                            Button(tr("Άνοιγμα ξανά")) { oauth.openInBrowser() }
                            Button(tr("Παράθυρο σύνδεσης")) { oauth.openSheet() }
                            Button(tr("Αντιγραφή συνδέσμου")) {
                                if let u = oauth.url { ShareLinks.copy(u) }
                            }
                            Button(tr("Άκυρο")) {
                                oauth.cancel()
                                waitingBrowser = false
                                busy = false
                            }
                        }
                        .buttonStyle(.link)
                        .font(.callout)
                    }
                    .multilineTextAlignment(.center)
                }

                HStack {
                    Button(tr("Ξέχασες τον κωδικό;"), action: forgot)
                    Spacer()
                    Button(tr("Νέος λογαριασμός")) { signupMode = true }
                }
                .buttonStyle(.link)
                .font(.callout)
                .padding(.top, 4)
            }
            .padding(32)
            .frame(width: 400)
            .museGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
            .sheet(isPresented: $signupMode) {
                SignupSheet(defaultEmail: login) { a in
                    Task { await store.signedIn(a) }
                }
                .environmentObject(store)
            }
        }
    }

    private func oauthButton(_ title: String, provider: String, systemImage: String) -> some View {
        Button {
            error = nil
            busy = true
            waitingBrowser = true
            oauth.start(provider: provider, store: store) { msg in
                busy = false
                waitingBrowser = false
                error = msg
            }
        } label: {
            Label(tr("Συνέχεια με \(title)"), systemImage: systemImage)
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 1.2))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .disabled(busy)
    }

    private func oauthAssetButton(_ title: String, provider: String, asset: String) -> some View {
        Button {
            error = nil
            busy = true
            waitingBrowser = true
            oauth.start(provider: provider, store: store) { msg in
                busy = false
                waitingBrowser = false
                error = msg
            }
        } label: {
            HStack(spacing: 8) {
                Image(asset).resizable().scaledToFit().frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 3))
                Text(tr("Συνέχεια με \(title)")).font(.headline)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 1.2))
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .disabled(busy)
    }

    private func submit() {
        guard !busy else { return }
        error = nil
        info = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let auth = try await API.shared.login(login.trimmingCharacters(in: .whitespaces), password)
                await store.signedIn(auth)
            } catch {
                self.error = error.isNetwork ? tr("Δεν ήταν δυνατή η σύνδεση με τον server") : error.localizedDescription
            }
        }
    }

    private func forgot() {
        let e = login.trimmingCharacters(in: .whitespaces)
        guard e.contains("@") else {
            error = tr("Γράψε το email σου πρώτα")
            return
        }
        Task {
            do {
                try await API.shared.forgot(e)
                info = tr("Αν υπάρχει λογαριασμός με αυτό το email, θα λάβεις οδηγίες.")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Sign-up: name, email, password (+ repeat) and the invite code — the same fields and validation
/// as the PC, Android and iPhone apps (`POST /auth/signup` with `inviteCode`).
/// OAuth (Google / Discord / Prentzas) also passes the invite, matching iOS signup.
private struct SignupSheet: View {
    let defaultEmail: String
    let done: (Auth) -> Void
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var repeatPassword = ""
    @State private var invite = ""
    @State private var busy = false
    @State private var waitingBrowser = false
    @State private var error: String?
    @StateObject private var oauth = OAuthFlow()

    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && email.contains("@")
            && password.count >= 8
            && password == repeatPassword
            && !invite.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tr("Νέος λογαριασμός")).font(.system(size: 22, weight: .heavy)).foregroundColor(.white)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .foregroundColor(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 8) {
                field(tr("Όνομα"), text: $name, secure: false)
                field(tr("Email"), text: $email, secure: false)
                field(tr("Κωδικός"), text: $password, secure: true)
                field(tr("Επανάληψη κωδικού"), text: $repeatPassword, secure: true)
                field(tr("Κωδικός πρόσκλησης (αν έχεις)"), text: $invite, secure: false)
                Text(tr("Η εγγραφή γίνεται μόνο με πρόσκληση. Χρειάζεσαι έγκυρο κωδικό πρόσκλησης."))
                    .font(.caption)
                    .foregroundColor(Theme.muted)
            }
            if let error {
                Text(error).font(.callout).foregroundColor(Color(red: 1, green: 0.55, blue: 0.6))
            }
            HStack {
                Spacer()
                Button(tr("Άκυρο")) { dismiss() }
                Button {
                    submit()
                } label: {
                    ZStack {
                        if busy { ProgressView().controlSize(.small) } else { Text(tr("Δημιουργία λογαριασμού")).font(.headline) }
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background(Capsule().fill(valid ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.card2)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || !valid)
            }
            HStack {
                Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
                Text(tr("ή")).font(.caption).foregroundColor(Theme.muted)
                Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
            }
            signupOauthAsset("Prentzas ID", provider: "prentzas", asset: "PrentzasID")
            signupOauth("Google", provider: "google", systemImage: "g.circle.fill")
            signupOauth("Discord", provider: "discord", systemImage: "gamecontroller.fill")
            if waitingBrowser {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(tr("Ολοκλήρωσε τη σύνδεση στον browser που άνοιξε…")).font(.callout).foregroundColor(Theme.muted)
                }
            }
        }
        .padding(26)
        .frame(width: 420)
        .background(Theme.card)
        .onAppear { email = defaultEmail }
    }

    /// OAuth during sign-up: always pass the invite (login-screen OAuth keeps empty invite).
    private func signupOauth(_ title: String, provider: String, systemImage: String) -> some View {
        Button {
            error = nil
            busy = true
            waitingBrowser = true
            oauth.start(provider: provider, store: store, invite: invite.trimmingCharacters(in: .whitespaces)) { msg in
                busy = false
                waitingBrowser = false
                if msg == nil { dismiss() } else { error = msg }
            }
        } label: {
            Label(tr("Συνέχεια με \(title)"), systemImage: systemImage)
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 1.2))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .disabled(busy)
    }

    private func signupOauthAsset(_ title: String, provider: String, asset: String) -> some View {
        Button {
            error = nil
            busy = true
            waitingBrowser = true
            oauth.start(provider: provider, store: store, invite: invite.trimmingCharacters(in: .whitespaces)) { msg in
                busy = false
                waitingBrowser = false
                if msg == nil { dismiss() } else { error = msg }
            }
        } label: {
            HStack(spacing: 8) {
                Image(asset).resizable().scaledToFit().frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 3))
                Text(tr("Συνέχεια με \(title)")).font(.headline)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 1.2))
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .disabled(busy)
    }

    private func field(_ title: String, text: Binding<String>, secure: Bool) -> some View {
        Group {
            if secure {
                SecureField(title, text: text).textContentType(.newPassword)
            } else {
                TextField(title, text: text).textContentType(title == tr("Email") ? .emailAddress : .name)
            }
        }
        .textFieldStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.25)))
    }

    private func submit() {
        guard !busy, valid else { return }
        error = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let auth = try await API.shared.signup(
                    name: name.trimmingCharacters(in: .whitespaces),
                    email: email.trimmingCharacters(in: .whitespaces),
                    password: password,
                    invite: invite.trimmingCharacters(in: .whitespaces)
                )
                dismiss()
                done(auth)
            } catch {
                self.error = error.isNetwork ? tr("Δεν ήταν δυνατή η σύνδεση με τον server") : error.localizedDescription
            }
        }
    }
}
