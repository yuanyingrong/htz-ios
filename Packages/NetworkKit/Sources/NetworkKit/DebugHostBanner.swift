import SwiftUI

#if DEBUG
/// Debug 包顶部可点开的连接地址标识，用来确认当前打的是本地还是生产。
public struct DebugHostBanner: View {
    @State private var expanded = false

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .semibold))
                    Text(summaryTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(APIHost.debugEndpointRows, id: \.label) { row in
                        HStack(alignment: .top, spacing: 6) {
                            Text(row.label)
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 44, alignment: .leading)
                            Text(row.value)
                                .font(.system(size: 10, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .foregroundStyle(.white.opacity(0.95))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
        }
        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 8)
    }

    private var summaryTitle: String {
        let hosts = [APIHost.main, APIHost.checkIn, WebPage.tenYears]
        if hosts.allSatisfy(APIHost.isLikelyLocal) {
            return "Debug · 主服务/打卡/H5 均为本地"
        }
        if hosts.allSatisfy(APIHost.isGuangzhouTest) {
            return "Debug · 主服务/打卡/H5 均为广州测试机"
        }
        if hosts.allSatisfy({ !APIHost.isLikelyLocal($0) && !APIHost.isGuangzhouTest($0) }) {
            return "Debug · 主服务/打卡/H5 均为生产"
        }
        return "Debug · 混合（点开看地址）"
    }
}

public extension APIHost {
    struct DebugEndpointRow: Equatable {
        public let label: String
        public let value: String
    }

    static var debugEndpointRows: [DebugEndpointRow] {
        [
            DebugEndpointRow(label: "主服务", value: main.absoluteString),
            DebugEndpointRow(label: "打卡", value: checkIn.absoluteString),
            DebugEndpointRow(label: "资料", value: personal.absoluteString),
            DebugEndpointRow(label: "搜索", value: search.absoluteString),
            DebugEndpointRow(label: "打卡H5", value: WebPage.tenYears.absoluteString),
            DebugEndpointRow(label: "善本H5", value: WebPage.shanben.absoluteString),
        ]
    }

    static func isLikelyLocal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "localhost"
            || host == "127.0.0.1"
            || host.hasPrefix("10.")
            || host.hasPrefix("192.168.")
            || host.hasPrefix("172.")
    }

    /// 广州单用户测试机（`yizhidao` / 119.91.239.58）。
    static func isGuangzhouTest(_ url: URL) -> Bool {
        url.host == "119.91.239.58"
    }
}
#endif
