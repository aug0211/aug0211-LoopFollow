// LoopFollow
// WatchTrioPushTokenWarning.swift

import SwiftUI

/// Fork: on the watch's remote screen while Trio reports that Apple rejected its push token. The
/// tiles stay as they are: the report can be minutes old, and a send is how a working token shows.
struct WatchTrioPushTokenWarning: View {
    let config: WatchConfig
    /// The token Apple last accepted a command from this watch for, and when.
    @AppStorage(Self.tokenKey) private var acceptedToken = ""
    @AppStorage(Self.timeKey) private var acceptedTime = 0.0

    private static let tokenKey = "trioPushAcceptedToken"
    private static let timeKey = "trioPushAcceptedAt"

    static func accepted(token: String) {
        UserDefaults.standard.set(token, forKey: tokenKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: timeKey)
    }

    private var checkedAt: Date? {
        config.trcTokenCheckedAt > 0 ? Date(timeIntervalSince1970: config.trcTokenCheckedAt) : nil
    }

    /// The newer of the iPhone's accepted send and this watch's, for the token Trio has now.
    private var acceptedAt: Date? {
        let own = acceptedToken == config.trcDeviceToken ? acceptedTime : 0
        let newest = max(own, config.trcTokenAcceptedAt)
        return newest > 0 ? Date(timeIntervalSince1970: newest) : nil
    }

    var body: some View {
        if config.remoteType == "Trio Remote Control",
           TrioPushToken.warns(status: TrioPushToken.Status(config.trcTokenStatus), checkedAt: checkedAt, acceptedAt: acceptedAt)
        {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(.orange)
                Text(TrioPushToken.watchWarning(checkedAt: checkedAt))
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(Color.orange.opacity(0.2))
            .cornerRadius(8)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        }
    }
}
