import Foundation

struct SparkleItem: Equatable, Sendable {
    let shortVersion: String?
    let buildVersion: String?
    let downloadURL: URL?
    let minimumSystemVersion: String?
    let channel: String?
    let link: URL?
    let publishedAt: String?

    var displayVersion: String? { shortVersion ?? buildVersion }
}

struct SparkleAppcast: Equatable, Sendable {
    let items: [SparkleItem]
    let channelLink: URL?
    let latest: SparkleItem?
}

enum SparkleAppcastParser {
    /// 解析失败（XML 非法/根不是 rss/channel）返回 nil；合法但无可用 item 返回 Appcast(latest: nil)。
    /// 解析使用 XMLParser，shouldResolveExternalEntities = false；data 预期已由调用方限制 ≤ 2MB。
    static func parse(data: Data,
                      currentOSVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
                      channel: String? = nil) -> SparkleAppcast? {
        let delegate = SparkleAppcastDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = delegate
        guard parser.parse(), delegate.isRSSChannel else { return nil }

        let targetChannel = channel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let channelFilter = (targetChannel?.isEmpty == false) ? targetChannel : nil
        let osVersion = "\(currentOSVersion.majorVersion).\(currentOSVersion.minorVersion).\(currentOSVersion.patchVersion)"

        let candidates = delegate.parsedItems.filter { parsed in
            let item = parsed.item
            guard let version = item.displayVersion?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !version.isEmpty else { return false }

            if let itemOS = parsed.os?.trimmingCharacters(in: .whitespacesAndNewlines),
               !itemOS.isEmpty,
               itemOS.lowercased() != "macos" {
                return false
            }

            if let minimum = item.minimumSystemVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
               !minimum.isEmpty,
               UpdateVersion.compare(osVersion, minimum) == .orderedAscending {
                return false
            }

            let itemChannel = item.channel?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasItemChannel = itemChannel?.isEmpty == false
            if let channelFilter {
                if hasItemChannel,
                   itemChannel?.lowercased() != channelFilter.lowercased() {
                    return false
                }
            } else {
                if hasItemChannel { return false }
                if hasPrereleaseMarker(version) { return false }
            }
            return true
        }

        var latest: SparkleItem?
        for parsed in candidates {
            let item = parsed.item
            guard let current = latest else {
                latest = item
                continue
            }
            let result = UpdateVersion.compare(item.displayVersion ?? "", current.displayVersion ?? "")
            if result == .orderedDescending || result == .orderedSame {
                latest = item
            }
        }

        return SparkleAppcast(items: delegate.parsedItems.map(\.item),
                              channelLink: delegate.channelLink,
                              latest: latest)
    }

    private static func hasPrereleaseMarker(_ version: String) -> Bool {
        let lowercased = version.lowercased()
        let markers = ["alpha", "beta", "rc", "dev", "preview", "nightly", "canary"]
        return markers.contains { lowercased.contains($0) }
    }
}

private final class SparkleAppcastDelegate: NSObject, XMLParserDelegate {
    struct ParsedItem {
        let item: SparkleItem
        let os: String?
    }

    private enum TextTarget {
        case channelLink
        case itemLink
        case itemPubDate
        case itemMinimumOS
        case itemChannel
    }

    private struct ItemBuilder {
        var shortVersion: String?
        var buildVersion: String?
        var downloadURL: URL?
        var sawFullEnclosure = false
        var minimumSystemVersion: String?
        var channel: String?
        var link: URL?
        var linkSeen = false
        var publishedAt: String?
        var os: String?
    }

    private(set) var parsedItems: [ParsedItem] = []
    private(set) var channelLink: URL?
    private(set) var rootName: String?
    private(set) var sawChannel = false

    private var stack: [String] = []
    private var builder: ItemBuilder?
    private var textTarget: TextTarget?
    private var textTargetDepth: Int?
    private var currentText = ""
    private var channelLinkSeen = false

    var isRSSChannel: Bool { rootName == "rss" && sawChannel }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        stack.append(elementName)
        let depth = stack.count

        if depth == 1 {
            rootName = elementName
            if elementName != "rss" { return }
        }

        if depth == 2, elementName == "channel", stack.first == "rss" {
            sawChannel = true
            return
        }

        if depth == 3, elementName == "item", stack.count == 3, stack[1] == "channel", stack[0] == "rss" {
            builder = ItemBuilder()
            textTarget = nil
            textTargetDepth = nil
            currentText = ""
            return
        }

        if builder != nil {
            if depth == 4, stack[2] == "item" {
                switch elementName {
                case "link":
                    beginText(.itemLink, depth: depth)
                case "pubDate":
                    beginText(.itemPubDate, depth: depth)
                case "sparkle:minimumSystemVersion", "minimumSystemVersion":
                    beginText(.itemMinimumOS, depth: depth)
                case "sparkle:channel", "channel":
                    beginText(.itemChannel, depth: depth)
                case "enclosure":
                    parseEnclosure(attributes: attributeDict)
                default:
                    break
                }
            } else if elementName == "enclosure" {
                parseEnclosure(attributes: attributeDict)
            }
            return
        }

        if depth == 3, elementName == "link", stack[1] == "channel", stack[0] == "rss" {
            beginText(.channelLink, depth: depth)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard textTarget != nil else { return }
        currentText += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard textTarget != nil else { return }
        currentText += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        if let target = textTarget,
           let targetDepth = textTargetDepth,
           stack.count == targetDepth {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            applyText(trimmed.isEmpty ? nil : trimmed, target: target)
            textTarget = nil
            textTargetDepth = nil
            currentText = ""
        }

        if stack.count == 3, elementName == "item", stack[2] == "item" {
            finalizeItem()
        }

        if !stack.isEmpty {
            stack.removeLast()
        }
    }

    private func beginText(_ target: TextTarget, depth: Int) {
        textTarget = target
        textTargetDepth = depth
        currentText = ""
    }

    private func applyText(_ text: String?, target: TextTarget) {
        switch target {
        case .channelLink:
            guard !channelLinkSeen else { return }
            channelLinkSeen = true
            if let text { channelLink = UpdateURL.web(string: text) }
        case .itemLink:
            guard var builder, !builder.linkSeen else { return }
            builder.linkSeen = true
            if let text { builder.link = UpdateURL.web(string: text) }
            self.builder = builder
        case .itemPubDate:
            guard var builder, builder.publishedAt == nil else { return }
            builder.publishedAt = text
            self.builder = builder
        case .itemMinimumOS:
            guard var builder, builder.minimumSystemVersion == nil else { return }
            builder.minimumSystemVersion = text
            self.builder = builder
        case .itemChannel:
            guard var builder, builder.channel == nil else { return }
            builder.channel = text
            self.builder = builder
        }
    }

    private func parseEnclosure(attributes: [String: String]) {
        guard var builder else { return }
        let delta = trimmedNonEmpty(attributes["sparkle:deltaFrom"]) ?? trimmedNonEmpty(attributes["deltaFrom"])
        if delta == nil, !builder.sawFullEnclosure {
            builder.sawFullEnclosure = true
            if let urlString = trimmedNonEmpty(attributes["url"]) {
                builder.downloadURL = UpdateURL.web(string: urlString)
            }
        }
        if builder.buildVersion == nil {
            builder.buildVersion = trimmedNonEmpty(attributes["sparkle:version"])
                ?? trimmedNonEmpty(attributes["version"])
        }
        if builder.shortVersion == nil {
            builder.shortVersion = trimmedNonEmpty(attributes["sparkle:shortVersionString"])
                ?? trimmedNonEmpty(attributes["shortVersionString"])
        }
        if builder.os == nil {
            builder.os = trimmedNonEmpty(attributes["sparkle:os"]) ?? trimmedNonEmpty(attributes["os"])
        }
        if builder.channel == nil {
            builder.channel = trimmedNonEmpty(attributes["sparkle:channel"])
                ?? trimmedNonEmpty(attributes["channel"])
        }
        self.builder = builder
    }

    private func finalizeItem() {
        guard let builder else { return }
        let item = SparkleItem(shortVersion: builder.shortVersion,
                               buildVersion: builder.buildVersion,
                               downloadURL: builder.downloadURL,
                               minimumSystemVersion: builder.minimumSystemVersion,
                               channel: builder.channel,
                               link: builder.link,
                               publishedAt: builder.publishedAt)
        parsedItems.append(ParsedItem(item: item, os: builder.os))
        self.builder = nil
        textTarget = nil
        textTargetDepth = nil
        currentText = ""
    }

    private func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
