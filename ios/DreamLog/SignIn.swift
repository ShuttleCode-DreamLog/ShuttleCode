import SwiftUI

// Sign-in follows the privacy notice, so the phone sends nothing before the notice is acknowledged and nothing but this form's
// request before it has an account.
struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var registering = false
    @State private var email = ""
    @State private var password = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Eyebrow(registering ? "New to DreamLog" : "Welcome back")
                TextField("Email", text: $email)
                    .textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.callout).field().accessibilityIdentifier("email")
                SecureField(registering ? "Password, 8 or more characters" : "Password", text: $password)
                    .textContentType(registering ? .newPassword : .password)
                    .font(.callout).field().accessibilityIdentifier("password")
                if let error = model.error { ErrorCard(error) }
                Button(registering ? "Create account" : "Sign in") { Task { await model.signIn(email: email, password: password, register: registering) } }
                    .buttonStyle(.primaryWide)
                    .disabled(!email.contains("@") || password.count < 8 || model.signingIn)
                    .padding(.top, 8).accessibilityIdentifier("submitAccount")
                Button(registering ? "I already have an account" : "Create an account") { registering.toggle(); model.error = nil }
                    .buttonStyle(.quiet).accessibilityIdentifier("switchAccountMode")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .dreamPage()
        .page(Header(registering ? "Create account" : "Sign in"), aboveBar: false)
    }
}
