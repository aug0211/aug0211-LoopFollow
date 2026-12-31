// LoopFollow
// TrioPushTokenWarning.swift

import SwiftUI

/// Fork: on the Remote screen while Trio reports that Apple rejected its push token. The command
/// buttons stay as they are: the report can be minutes old, and a send is how a working token shows.
struct TrioPushTokenWarning: View {
    @ObservedObject private var status = Storage.shared.trioPushTokenStatus
    @ObservedObject private var checkedAt = Storage.shared.trioPushTokenCheckedAt
    @ObservedObject private var token = Storage.shared.deviceToken
    @ObservedObject private var acceptedToken = Storage.shared.trioPushAcceptedToken
    @ObservedObject private var acceptedAt = Storage.shared.trioPushAcceptedAt

    private var warns: Bool {
        TrioPushToken.warns(
            status: TrioPushToken.Status(status.value),
            checkedAt: checkedAt.value,
            // An acceptance counts only for the token Trio has now.
            acceptedAt: acceptedToken.value == token.value ? acceptedAt.value : nil
        )
    }

    var body: some View {
        if warns {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text(TrioPushToken.warning(checkedAt: checkedAt.value))
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color.orange.opacity(0.15))
            .cornerRadius(12)
            .padding(.horizontal)
            .accessibilityElement(children: .combine)
        }
    }
}
