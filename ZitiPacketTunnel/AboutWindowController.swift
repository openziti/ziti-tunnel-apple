//
// Copyright NetFoundry Inc.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
// https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

import Cocoa

/// About window: app identity, app + OpenZiti dependency versions, and links to the
/// privacy policy, terms of service, and third party licenses.
class AboutWindowController: NSWindowController, NSWindowDelegate {
    static let shared = AboutWindowController()

    private var licensesWindow:NSWindow?

    private init() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "About \(Version.appName)"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let content = buildContent()
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(self)
        window?.makeKeyAndOrderFront(self)
    }

    // MARK: - Layout

    private static let contentWidth:CGFloat = 380
    private static let margin:CGFloat = 24

    private func buildContent() -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 96).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let name = NSTextField(labelWithString: Version.appName)
        name.font = .systemFont(ofSize: 18, weight: .semibold)

        let copyBtn = NSButton(title: "Copy", target: self, action: #selector(copyVersions(_:)))
        copyBtn.bezelStyle = .inline
        copyBtn.controlSize = .small
        copyBtn.toolTip = "Copy versions and crypto details to the clipboard"

        // info sections (versions, crypto), with the copy button on the first, then the links
        var sections = Version.sections.enumerated().map { (i, sect) in
            section(sect.title, accessory: i == 0 ? copyBtn : nil, content: itemsGrid(sect.items))
        }
        sections.append(section("Legal", accessory: nil, content: linksStack()))

        let stack = NSStackView(views: [icon, name] + sections)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 18
        stack.setCustomSpacing(8, after: icon)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: AboutWindowController.margin,
                                        bottom: 20, right: AboutWindowController.margin)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalToConstant: AboutWindowController.contentWidth).isActive = true
        sections.forEach {
            $0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * AboutWindowController.margin).isActive = true
        }

        if let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String {
            let label = NSTextField(labelWithString: copyright)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            stack.addArrangedSubview(label)
        }
        return stack
    }

    /// Section title (with optional trailing accessory) above a rounded card holding `content`
    private func section(_ title:String, accessory:NSView?, content:NSView) -> NSView {
        let label = NSTextField(labelWithString: title.uppercased())
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        label.textColor = .secondaryLabelColor

        let titleRow = NSStackView(views: [label])
        titleRow.orientation = .horizontal
        if let accessory = accessory {
            titleRow.addView(accessory, in: .trailing)
        }

        let card = CardView()
        card.wantsLayer = true
        card.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10)
        ])

        let s = NSStackView(views: [titleRow, card])
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 6
        s.translatesAutoresizingMaskIntoConstraints = false
        titleRow.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -8).isActive = true
        card.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
        titleRow.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 0)
        return s
    }

    private func itemsGrid(_ items:[Version.Item]) -> NSView {
        let rows:[[NSView]] = items.map { c in
            let name = NSTextField(labelWithString: c.name)
            name.setContentCompressionResistancePriority(.required, for: .horizontal)
            let vers = NSTextField(labelWithString: c.version)
            vers.isSelectable = true
            vers.textColor = .secondaryLabelColor
            vers.alignment = .right
            vers.lineBreakMode = .byTruncatingMiddle
            vers.toolTip = c.version
            vers.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return [name, vers]
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 6
        grid.columnSpacing = 12
        grid.column(at: 1).xPlacement = .trailing
        return grid
    }

    private func linksStack() -> NSView {
        let links:[(String, Selector)] = [
            ("Privacy Policy", #selector(openPrivacyPolicy(_:))),
            ("Terms of Service", #selector(openTerms(_:))),
            ("Third Party Licenses", #selector(showLicenses(_:)))
        ]
        var views:[NSView] = []
        for (i, (title, action)) in links.enumerated() {
            if i > 0 {
                let sep = NSBox()
                sep.boxType = .separator
                views.append(sep)
            }
            views.append(linkRow(title, action: action))
        }
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 6
        views.forEach { $0.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true }
        return s
    }

    /// Full-width borderless button with a trailing chevron, like an iOS disclosure row
    private func linkRow(_ title:String, action:Selector) -> NSView {
        let btn = NSButton(title: title, target: self, action: action)
        btn.isBordered = false
        btn.alignment = .left
        btn.contentTintColor = .linkColor
        btn.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        btn.imagePosition = .imageTrailing
        btn.imageHugsTitle = false
        btn.setButtonType(.momentaryChange)
        return btn
    }

    // MARK: - Actions

    @objc func copyVersions(_ sender: Any?) {
        let text = Version.detailsText
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func openPrivacyPolicy(_ sender: Any?) {
        if let url = Version.infoUrl("PRIVACY_POLICY_URL") { NSWorkspace.shared.open(url) }
    }

    @objc func openTerms(_ sender: Any?) {
        if let url = Version.infoUrl("TERMS_URL") { NSWorkspace.shared.open(url) }
    }

    @objc func showLicenses(_ sender: Any?) {
        if licensesWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: true)
            window.title = "Third Party Licenses"
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 360, height: 240)

            let scroll = NSTextView.scrollableTextView()
            if let tv = scroll.documentView as? NSTextView {
                tv.isEditable = false
                tv.textContainerInset = NSSize(width: 12, height: 12)
                if let url = Bundle.main.url(forResource: "Credits", withExtension: "rtf"),
                   let str = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
                    // rtf text is black; follow light/dark appearance, leaving links alone
                    let text = NSMutableAttributedString(attributedString: str)
                    let all = NSRange(location: 0, length: text.length)
                    text.enumerateAttribute(.link, in: all) { link, range, _ in
                        if link == nil {
                            text.addAttribute(.foregroundColor, value: NSColor.textColor, range: range)
                        }
                    }
                    tv.textStorage?.setAttributedString(text)
                } else {
                    zLog.error("Unable to load Credits.rtf")
                    tv.string = "Unable to load third party licenses."
                }
            }
            window.contentView = scroll
            window.center()
            licensesWindow = window
        }
        licensesWindow?.makeKeyAndOrderFront(self)
    }

    // MARK: - NSWindowDelegate

    /// The licenses window is opened from About, so it goes away with it
    func windowWillClose(_ notification: Notification) {
        licensesWindow?.close()
    }
}

/// Rounded, subtly filled container that follows light/dark appearance
private class CardView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.04).cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
}
