import SwiftUI

/// Second half of the password reset: the code from the email, and the new
/// password.
///
/// A code typed into the app rather than a link tapped in the email, because a
/// link needs a web page to land on and there is no web frontend. Universal
/// links into the app would be the nicer answer and need an Apple Developer
/// Program membership and an associated domain, neither of which exists yet.
///
/// The screen deliberately never claims the address has an account -- the
/// request endpoint answers identically either way, so the heading says "If
/// that email has an account". A screen that said "We sent you a code" would
/// quietly turn the login form into a way to ask whether somebody is a
/// customer.
struct PasswordResetView: View {
    let email: String
    /// Hands the new password back so the login screen can prefill and the
    /// customer does not type it twice in a row.
    var onFinished: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var code = ""
    @State private var newPassword = ""
    @State private var showPassword = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var notice: String?

    @FocusState private var focusedField: Field?
    private enum Field { case code, password }

    private static let codeLength = 6
    private static let minPasswordLength = 8

    private var canSubmit: Bool {
        code.count == Self.codeLength && newPassword.count >= Self.minPasswordLength && !isLoading
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: LucakuSpacing.sp4) {
                    Text("If that email has an account, we sent a six-digit code to \(email). It expires in 15 minutes.")
                        .font(.system(size: 15))
                        .foregroundStyle(LucakuColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 10) {
                        field(icon: "number") {
                            TextField("Six-digit code", text: $code)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)  // lets iOS offer the code from the email
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                                .tracking(4)
                                .focused($focusedField, equals: .code)
                                .onChange(of: code) { _, nuevo in
                                    // Digits only, and never longer than the code:
                                    // a paste from the email can carry spaces.
                                    let digits = nuevo.filter(\.isNumber)
                                    let trimmed = String(digits.prefix(Self.codeLength))
                                    if trimmed != nuevo { code = trimmed }
                                }
                        }
                        field(icon: "lock") {
                            HStack(spacing: 0) {
                                Group {
                                    if showPassword {
                                        TextField("New password (8+ characters)", text: $newPassword)
                                    } else {
                                        SecureField("New password (8+ characters)", text: $newPassword)
                                    }
                                }
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.newPassword)
                                .focused($focusedField, equals: .password)
                                Button { showPassword.toggle() } label: {
                                    Image(systemName: showPassword ? "eye.slash" : "eye")
                                        .font(.system(size: 22))
                                        .foregroundStyle(LucakuColor.textSecondary)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(showPassword ? "Hide password" : "Show password")
                            }
                        }
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(LucakuColor.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let notice {
                        Text(notice)
                            .font(.system(size: 14))
                            .foregroundStyle(LucakuColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        Group {
                            if isLoading {
                                ProgressView().tint(LucakuColor.bg)
                            } else {
                                Text("Change password").font(.system(size: 17, weight: .bold))
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(LucakuColor.onPrimaryFill)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(LucakuColor.primaryFill))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.4)

                    Button("Send a new code") { Task { await resend() } }
                        .font(.system(size: 15))
                        .foregroundStyle(LucakuColor.textSecondary)
                        .frame(maxWidth: .infinity)
                        .disabled(isLoading)
                }
                .padding(LucakuSpacing.sp4)
            }
            .background(LucakuColor.bg)
            .navigationTitle("Reset password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onAppear { focusedField = .code }
    }

    private func field<Content: View>(icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: LucakuSpacing.sp3) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(LucakuColor.textSecondary)
                .frame(width: 26)
            content()
                .font(.system(size: 17))
                .foregroundStyle(LucakuColor.textPrimary)
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LucakuColor.surface))
    }

    private func submit() async {
        errorMessage = nil
        notice = nil
        isLoading = true
        defer { isLoading = false }

        do {
            _ = try await APIClient.shared.resetPassword(email: email, code: code, newPassword: newPassword)
            // Hand the password back before dismissing: every session was just
            // signed out server-side, so the customer has to sign in again and
            // should not have to retype what they just chose.
            onFinished(newPassword)
            dismiss()
        } catch {
            errorMessage = "That code is not valid, or it has expired. Try again, or send a new code."
            focusedField = .code
        }
    }

    private func resend() async {
        errorMessage = nil
        isLoading = true
        defer { isLoading = false }

        // The previous code stops working the moment a new one is issued, so
        // clear the field rather than leave a stale code sitting in it.
        code = ""
        _ = try? await APIClient.shared.forgotPassword(email: email)
        notice = "If that email has an account, a new code is on its way."
        focusedField = .code
    }
}
