import Foundation
import AppKit
import TabbyCore
import TabbyTerminal

@main
struct TabbySelfTest {
    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
    }

    static func assertEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String) {
        if a != b {
            fputs("FAIL: \(msg) (got \(a), expected \(b))\n", stderr)
            exit(1)
        }
    }

    @MainActor
    static func main() async throws {
        print("Running TabbySwift native ARM64 test suite...")

        // 1. Color Schemes (191 bundled)
        let schemes = ColorSchemeRegistry.shared.schemes
        assertTrue(schemes.count >= 190, "Expected >=190 color schemes, got \(schemes.count)")
        let def = ColorSchemeRegistry.shared.scheme(named: "Tabby Default")
        assertEqual(def.name, "Tabby Default", "Default scheme name")
        assertEqual(def.colors.count, 16, "16 ANSI colors")
        print("  [PASS] ColorSchemeRegistry (\(schemes.count) schemes loaded)")

        // 2. VTParser TrueColor + Bold + CUP
        let buffer = TerminalBuffer(cols: 40, rows: 10)
        let parser = VTParser(buffer: buffer)
        parser.feed(Data("\u{1B}[1;38;2;255;100;50mHello\u{1B}[0m World".utf8))
        let line0 = buffer.absoluteLine(at: 0)!
        assertEqual(line0.plainText, "Hello World", "Plain text")
        assertEqual(line0.cells[0].fg, .rgb(255, 100, 50), "TrueColor FG")
        assertTrue(line0.cells[0].attributes.contains(.bold), "Bold attribute")
        parser.feed(Data("\u{1B}[3;5HXYZ".utf8))
        assertEqual(buffer.cursorRow, 2, "CUP row")
        assertEqual(buffer.cursorCol, 7, "CUP col")
        print("  [PASS] VTParser TrueColor, SGR & Cursor Movement")

        // 3. CJK Wide Characters
        let cjkBuf = TerminalBuffer(cols: 20, rows: 5)
        let cjkParser = VTParser(buffer: cjkBuf)
        cjkParser.feed(Data("你好A".utf8))
        let cjkLine = cjkBuf.absoluteLine(at: 0)!
        assertEqual(cjkLine.cells[0].character, "你", "CJK char 0")
        assertTrue(cjkLine.cells[0].attributes.contains(.wideChar), "Wide char flag")
        assertTrue(cjkLine.cells[1].attributes.contains(.wideContinuation), "Wide continuation")
        assertEqual(cjkLine.cells[4].character, "A", "ASCII after CJK")
        assertEqual(cjkBuf.cursorCol, 5, "Cursor col after CJK")
        print("  [PASS] VTParser CJK East Asian Wide characters")

        // 4. Alternate Screen & OSC 0/7
        let oscBuf = TerminalBuffer(cols: 40, rows: 10)
        let oscParser = VTParser(buffer: oscBuf)
        var title = ""
        var cwd = ""
        oscParser.onTitleChange = { title = $0 }
        oscParser.onCWDChange = { cwd = $0 }
        oscParser.feed(Data("Primary\u{1B}]0;TabbyTitle\u{07}\u{1B}]7;file://mac/Users/test\u{07}".utf8))
        assertEqual(title, "TabbyTitle", "OSC 0 title")
        assertEqual(cwd, "/Users/test", "OSC 7 cwd")
        oscParser.feed(Data("\u{1B}[?1049hAltMode".utf8))
        assertTrue(oscBuf.isUsingAlternateScreen, "Entered alt screen")
        assertEqual(oscBuf.absoluteLine(at: 0)!.plainText, "AltMode", "Alt text")
        oscParser.feed(Data("\u{1B}[?1049l".utf8))
        assertTrue(!oscBuf.isUsingAlternateScreen, "Exited alt screen")
        assertEqual(oscBuf.absoluteLine(at: 0)!.plainText, "Primary", "Restored primary")
        print("  [PASS] VTParser Alternate Screen (?1049) & OSC 0/7")

        // 5. Search & Selection
        let sBuf = TerminalBuffer(cols: 40, rows: 5)
        let sParser = VTParser(buffer: sBuf)
        sParser.feed(Data("alpha beta gamma\r\nbeta delta BETA".utf8))
        let matches = sBuf.search(query: "beta", caseSensitive: false, isRegex: false)
        assertEqual(matches.count, 3, "Case-insensitive search count")
        sBuf.selection = TerminalSelection(start: TerminalPoint(row: 0, col: 6), end: TerminalPoint(row: 0, col: 9))
        assertEqual(sBuf.selectedText(), "beta", "Selection extraction")
        print("  [PASS] TerminalBuffer Search & Selection")

        // 6. Split Layout Engine
        let p1 = UUID(), p2 = UUID(), p3 = UUID()
        var tree = SplitNode.leaf(paneID: p1)
        tree = tree.splitting(paneID: p1, direction: .right, newPaneID: p2)
        tree = tree.splitting(paneID: p2, direction: .bottom, newPaneID: p3)
        assertEqual(tree.paneCount, 3, "Pane count")
        assertEqual(tree.neighbor(of: p1, direction: .right), p2, "Spatial neighbor right")
        assertEqual(tree.neighbor(of: p2, direction: .bottom), p3, "Spatial neighbor bottom")
        let afterClose = tree.removing(paneID: p2)!
        assertEqual(afterClose.paneCount, 2, "Pane count after remove")
        print("  [PASS] SplitLayoutEngine recursive split & spatial navigation")

        // 7. SSH Config Parser
        let sshCfg = """
        Host prod-api
            HostName 10.0.1.42
            User deploy
            Port 2222
            ProxyJump bastion
            LocalForward 8080 127.0.0.1:80
        """
        let parsed = SSHConfigParser.parse(content: sshCfg)
        assertEqual(parsed.count, 1, "SSH config host count")
        assertEqual(parsed[0].sshOptions?.port, 2222, "SSH port")
        assertEqual(parsed[0].sshOptions?.jumpHost, "bastion", "SSH jump host")
        assertEqual(parsed[0].sshOptions?.forwardedPorts.count, 1, "SSH port forward")
        print("  [PASS] SSHConfigParser")

        // 8. AES-256-GCM Vault roundtrip
        let tmpVault = FileManager.default.temporaryDirectory.appendingPathComponent("tabby-selftest-\(UUID().uuidString).enc")
        defer { try? FileManager.default.removeItem(at: tmpVault) }
        let vault = VaultService(vaultFileURL: tmpVault)
        try vault.enable(passphrase: "master-pass-123")
        try vault.addOrUpdateSecret(type: "ssh:password", key: "root@host:22", value: "s3cr3t!")
        vault.lock()
        assertTrue(!vault.isUnlocked, "Vault locked")
        try vault.unlock(passphrase: "master-pass-123")
        assertEqual(vault.getSecret(type: "ssh:password", key: "root@host:22"), "s3cr3t!", "Decrypted secret")
        print("  [PASS] VaultService AES-256-GCM + PBKDF2-HMAC-SHA256")

        // 9. Linkifier
        let links = Linkifier.detectLinks(in: "Check https://github.com/Eugeny/tabby now.")
        assertEqual(links.count, 1, "URL detection")
        print("  [PASS] Linkifier")

        // 10. Real macOS PTY spawn
        let sema = DispatchSemaphore(value: 0)
        let ptyProfile = Profile(
            type: .local,
            name: "PTY Test",
            localOptions: LocalProfileOptions(command: "/bin/sh", args: ["-c", "echo TABBY_SWIFT_PTY_OK"])
        )
        let session = LocalPTYSession(profile: ptyProfile)
        var captured = ""
        session.onData = { data in
            if let s = String(data: data, encoding: .utf8) {
                captured += s
                if captured.contains("TABBY_SWIFT_PTY_OK") {
                    sema.signal()
                }
            }
        }
        session.start(cols: 80, rows: 24)
        let res = sema.wait(timeout: .now() + 5.0)
        session.close()
        assertTrue(res == .success, "Real forkpty() output verified")
        print("  [PASS] LocalPTYSession (native Darwin forkpty)")

        // 11. LocalizationService defaults to zh-CN and switches languages
        let i18n = LocalizationService.shared
        assertEqual(i18n.language, .zhHans, "Default language should be zh-CN")
        assertEqual(i18n.t("sidebar.connections"), "连接管理", "zh-CN translation")
        i18n.language = .en
        assertEqual(i18n.t("sidebar.connections"), "Connections", "en-US translation")
        i18n.language = .zhHant
        assertEqual(i18n.t("sidebar.connections"), "連線管理", "zh-TW translation")
        i18n.language = .ja
        assertEqual(i18n.t("sidebar.connections"), "接続管理", "ja-JP translation")
        i18n.language = .zhHans
        print("  [PASS] LocalizationService (default zh-CN + 4 locales)")

        // 12. TabbyConfig backward-compatible decoding (legacy v1 JSON without language/showSidebar)
        let legacyJSON = """
        {
          "version": 1,
          "appearance": { "colorSchemeName": "Tabby Default" }
        }
        """
        let decoded = try JSONDecoder().decode(TabbyConfig.self, from: Data(legacyJSON.utf8))
        assertEqual(decoded.language, .zhHans, "Legacy config defaults to zh-CN")
        assertTrue(decoded.appearance.showSidebar, "Legacy config defaults to sidebar visible")
        assertEqual(decoded.appearance.sidebarWidth, 265, "Legacy config default sidebar width")
        print("  [PASS] TabbyConfig backward-compatible decoding")

        // 13. SSHKeyManager generation & scanning in temp directory
        let tmpSSH = FileManager.default.temporaryDirectory.appendingPathComponent("tabby-ssh-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpSSH) }
        let keyMgr = SSHKeyManager(sshDirectoryURL: tmpSSH)
        let generated = try await keyMgr.generateKey(name: "test_ed25519", algorithm: .ed25519, comment: "test@tabbyswift", passphrase: "")
        assertEqual(generated.name, "test_ed25519", "Generated key name")
        assertTrue(generated.publicKeyPath != nil, "Public key path exists")
        assertTrue(!(generated.publicKeyContent ?? "").isEmpty, "Public key content non-empty")
        assertTrue(generated.keyType.uppercased().contains("ED25519"), "Key type ED25519")
        try keyMgr.deleteKey(generated)
        assertTrue(!FileManager.default.fileExists(atPath: generated.privateKeyPath), "Deleted private key file")
        print("  [PASS] SSHKeyManager (ed25519 generate, inspect, delete)")

        // 14. Zmodem protocol CRC-16, ZDLE escape & ZFILE payload parsing
        let crc = ZmodemHandler.crc16([0x01, 0x00, 0x00, 0x00, 0x23])
        assertTrue(crc != 0, "CRC-16 computed")
        let escaped = ZmodemHandler.zdleEscape(Data([0x41, 0x18, 0x11, 0x42]))
        assertEqual(escaped, Data([0x41, 0x18, 0x58, 0x18, 0x51, 0x42]), "ZDLE escape")
        let zfilePayload = Data("report.tar.gz\01048576 0 0\0".utf8)
        let (zfName, zfSize) = ZmodemHandler.parseZFilePayload(zfilePayload)
        assertEqual(zfName, "report.tar.gz", "ZFILE filename")
        assertEqual(zfSize, 1048576, "ZFILE size")
        let parsedHex = ZmodemHandler.parseHeader(from: Data("**\u{18}B0100000023be50\r\n".utf8))
        assertEqual(parsedHex?.type, ZmodemHandler.ZRINIT, "Parsed hex ZRINIT header")
        print("  [PASS] ZmodemHandler (CRC-16, ZDLE, ZFILE & Hex header)")

        // 15. NativeTerminalView offscreen CoreText rendering verification (ensures ASCII + CJK render visibly in flipped view)
        let renderCtrl = TerminalController(profile: Profile(type: .local, name: "RenderTest"))
        renderCtrl.parser.feed(Data("root@nuc:~# ls -la 测试".utf8))
        let termView = NativeTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 120))
        termView.controller = renderCtrl
        termView.colorScheme = .tabbyDefault
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 400,
            pixelsHigh: 120,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        if let gCtx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = gCtx
            // Match AppKit flipped coordinate system for isFlipped = true
            let cg = gCtx.cgContext
            cg.translateBy(x: 0, y: 120)
            cg.scaleBy(x: 1, y: -1)
            termView.draw(termView.bounds)
        }
        NSGraphicsContext.restoreGraphicsState()
        let bgSample = rep.colorAt(x: 380, y: 100)!
        var nonBgPixels = 0
        for y in 6..<30 {
            for x in 8..<220 {
                if let px = rep.colorAt(x: x, y: y) {
                    let dr = abs(px.redComponent - bgSample.redComponent)
                    let dg = abs(px.greenComponent - bgSample.greenComponent)
                    let db = abs(px.blueComponent - bgSample.blueComponent)
                    if dr + dg + db > 0.15 {
                        nonBgPixels += 1
                    }
                }
            }
        }
        assertTrue(nonBgPixels > 150, "Expected visible rendered glyph pixels in row 0, got \(nonBgPixels)")
        print("  [PASS] NativeTerminalView CoreText glyph rendering (\(nonBgPixels) foreground pixels verified)")

        print("ALL 15/15 TEST SUITES PASSED!")
    }
}
