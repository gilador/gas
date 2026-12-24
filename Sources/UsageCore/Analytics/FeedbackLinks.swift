import Foundation

public enum FeedbackLinks {
    public static let repo = URL(string: "https://github.com/gilador/gas")!
    public static let homepage = URL(string: "https://gas.gor84.com/")!

    public static func bug(appVersion: String, os: String) -> URL {
        issue(template: "bug_report.yml", appVersion: appVersion, os: os)
    }

    public static func feature(appVersion: String, os: String) -> URL {
        issue(template: "feature_request.yml", appVersion: appVersion, os: os)
    }

    private static func issue(template: String, appVersion: String, os: String) -> URL {
        var c = URLComponents(url: repo.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "template", value: template),
            URLQueryItem(name: "version", value: appVersion),
            URLQueryItem(name: "os", value: os),
        ]
        return c.url!
    }
}
