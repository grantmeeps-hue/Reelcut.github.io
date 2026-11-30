//  Reelcut.swift: the whole Reelcut app in ONE file for Xcode (iPhone, iPad and Mac).
//
//  SET UP (about 5 minutes)
//  1. Xcode > File > New > Project > Multiplatform > App. Product Name: Reelcut. Interface: SwiftUI.
//  2. Delete the two Swift files Xcode created (ContentView.swift and ReelcutApp.swift).
//  3. Drag THIS file into the project and tick the app target. Nothing else is needed: the web app is inside.
//  4. Target > Info > add these 4 keys (iPhone/iPad crash without them when you pick or record a video):
//       Privacy - Camera Usage Description                 Reelcut can record videos for your edits.
//       Privacy - Microphone Usage Description             Reelcut records sound with your videos.
//       Privacy - Photo Library Usage Description          Reelcut lets you pick videos and photos to edit.
//       Privacy - Photo Library Additions Usage Description  Reelcut saves your finished videos to Photos.
//  5. Mac only: Target > Signing & Capabilities > App Sandbox > tick
//       Outgoing Connections (Client)    and    User Selected File: Read/Write
//  6. Choose an iPhone simulator, your iPhone, or "My Mac" and press Run (⌘R).
//
//  WHAT THE SWIFT PART DOES
//  - Shows Reelcut full screen with inline and full-screen video.
//  - Keeps your account, folders and videos as files in Application Support, so they stay after the app closes.
//  - Exported videos and backups open the Share sheet (Save Video, Files, AirDrop) or a Save dialog on Mac.
//  - Phone, FaceTime, email and web links open in their own apps. Mac file buttons open the normal Open dialog.
//  - Online sharing: when the two lines at the top of the web app (REELCUT_ONLINE) hold your Supabase URL and key,
//    everyone's videos, accounts, likes, comments and chats are shared between all devices. Without them each copy
//    keeps its own data (use "Save backup file" / "Open backup file" in the account menu to move it).

import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

@main
struct ReelcutApp: App {
    var body: some Scene {
        WindowGroup {
            ReelcutWebView()
                .ignoresSafeArea()
                .background(Color.black)
            #if os(macOS)
                .frame(minWidth: 900, minHeight: 640)
            #endif
        }
    }
}

#if os(iOS)
typealias PlatformRepresentable = UIViewRepresentable
#else
typealias PlatformRepresentable = NSViewRepresentable
#endif

struct ReelcutWebView: PlatformRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    #if os(iOS)
    func makeUIView(context: Context) -> WKWebView { context.coordinator.makeWebView() }
    func updateUIView(_ webView: WKWebView, context: Context) {}
    #else
    func makeNSView(context: Context) -> WKWebView { context.coordinator.makeWebView() }
    func updateNSView(_ webView: WKWebView, context: Context) {}
    #endif

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {

        /// Application Support/Reelcut: "web" holds the page, "Store" holds your data and videos.
        private let rootDir: URL = {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Reelcut", isDirectory: true)
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            return base
        }()
        private var storeDir: URL {
            let dir = rootDir.appendingPathComponent("Store", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }

        func makeWebView() -> WKWebView {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()

            let content = WKUserContentController()
            content.add(self, name: "reelcutSave")
            content.addScriptMessageHandler(self, contentWorld: .page, name: "reelcutStore")
            config.userContentController = content

            #if os(iOS)
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = []
            #endif
            if #available(iOS 15.4, macOS 12.3, *) {
                config.preferences.isElementFullscreenEnabled = true
            }

            let webView = WKWebView(frame: .zero, configuration: config)
            webView.navigationDelegate = self
            webView.uiDelegate = self
            if #available(iOS 16.4, macOS 13.3, *) {
                webView.isInspectable = true // debug with Safari > Develop
            }
            #if os(iOS)
            webView.isOpaque = false
            webView.backgroundColor = .black
            webView.scrollView.backgroundColor = .black
            webView.scrollView.contentInsetAdjustmentBehavior = .never
            webView.scrollView.bounces = false
            #endif

            // Write the built-in page to disk and open it from there (a real file location keeps storage and security features working).
            let webDir = rootDir.appendingPathComponent("web", isDirectory: true)
            try? FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
            let page = webDir.appendingPathComponent("index.html")
            do {
                try reelcutHTML.write(to: page, atomically: true, encoding: .utf8)
                webView.loadFileURL(page, allowingReadAccessTo: webDir)
            } catch {
                webView.loadHTMLString(reelcutHTML, baseURL: nil)
            }
            return webView
        }

        // MARK: Save exported videos and backups ("reelcutSave")

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "reelcutSave",
                  let body = message.body as? [String: Any],
                  let name = body["filename"] as? String,
                  let base64 = body["data"] as? String,
                  let data = Data(base64Encoded: base64) else { return }
            let safeName = (name as NSString).lastPathComponent
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(safeName.isEmpty ? "reelcut-video.mp4" : safeName)
            do { try data.write(to: file, options: .atomic) } catch { return }
            presentSave(file)
        }

        private func presentSave(_ file: URL) {
            #if os(iOS)
            let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            guard let root = UIApplication.shared.connectedScenes
                .compactMap({ ($0 as? UIWindowScene)?.keyWindow })
                .first?.rootViewController else { return }
            var top = root
            while let shown = top.presentedViewController { top = shown }
            if let pop = sheet.popoverPresentationController { // iPad needs an anchor point
                pop.sourceView = top.view
                pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 90, width: 1, height: 1)
            }
            top.present(sheet, animated: true)
            #else
            let panel = NSSavePanel()
            panel.nameFieldStringValue = file.lastPathComponent
            panel.begin { result in
                guard result == .OK, let dest = panel.url else { return }
                try? FileManager.default.removeItem(at: dest)
                try? FileManager.default.copyItem(at: file, to: dest)
            }
            #endif
        }

        // MARK: Keep data and videos between launches ("reelcutStore")

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            guard let body = message.body as? [String: Any],
                  let op = body["op"] as? String,
                  let id = body["id"] as? String,
                  id.range(of: "^[A-Za-z0-9_-]{1,120}$", options: .regularExpression) != nil else {
                replyHandler(nil, "bad request"); return
            }
            let file = storeDir.appendingPathComponent(id)
            let typeFile = storeDir.appendingPathComponent(id + ".type")
            switch op {
            case "put":
                guard let base64 = body["data"] as? String, let data = Data(base64Encoded: base64) else {
                    replyHandler(nil, "bad data"); return
                }
                do {
                    try data.write(to: file, options: .atomic)
                    try ((body["type"] as? String) ?? "").write(to: typeFile, atomically: true, encoding: .utf8)
                    replyHandler(true, nil)
                } catch {
                    replyHandler(nil, error.localizedDescription)
                }
            case "get":
                guard let data = try? Data(contentsOf: file) else { replyHandler(NSNull(), nil); return }
                let type = (try? String(contentsOf: typeFile, encoding: .utf8)) ?? ""
                replyHandler(["data": data.base64EncodedString(), "type": type], nil)
            case "del":
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.removeItem(at: typeFile)
                replyHandler(true, nil)
            default:
                replyHandler(nil, "unknown op")
            }
        }

        // MARK: Calls, FaceTime, email and websites open in their own apps

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
                decisionHandler(.allow); return
            }
            if ["file", "about", "blob", "data"].contains(scheme) {
                decisionHandler(.allow); return
            }
            if ["tel", "facetime", "facetime-audio", "sms", "mailto"].contains(scheme) || navigationAction.navigationType == .linkActivated {
                openOutside(url)
                decisionHandler(.cancel); return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { openOutside(url) }
            return nil
        }

        private func openOutside(_ url: URL) {
            #if os(iOS)
            UIApplication.shared.open(url)
            #else
            NSWorkspace.shared.open(url)
            #endif
        }

        // MARK: Mac "choose a file" buttons

        #if os(macOS)
        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.begin { result in completionHandler(result == .OK ? panel.urls : nil) }
        }
        #endif
    }
}

// MARK: - The Reelcut web app (editor, Home, Scrolls, Chats, Library, Terms of Service), built in.
// To update the app later, replace everything between the two ##""" lines with a new index.html.
let reelcutHTML = ##"""
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>Reelcut Studio</title>
<meta name="theme-color" content="#0b0c10">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="apple-mobile-web-app-title" content="Reelcut">
<link rel="apple-touch-icon" href="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAALQAAAC0CAIAAACyr5FlAAAG8UlEQVR42u3dyXLbRhCA4Z6ueUKAtJOTXRUlp+yx4022Ijuy41Xy9gqxREq+Km83OVDiJgwIiCAI9Px9EcUagYPmp57B7qSVCD/cmv3iZm/PvZb461D8fsVmBa9DWZuKzWqvxeUCqzeLt3F7Jy18a26DIL6/1UROkbFiLdyTUW9wzEwgY/MyFsrJ41FHcYSdW6u+QmRsUMaCkt1RV3CEndtVeoyMdmRMe+h2x9vEEXZu1+0xMtqRMX3tHl2fiCLDsAwRCc+HrVaO8N3tNXuMjHZkzL92D8cbrxzI6KMMcRJeDDeLAxk9lXHRoqYPV4PFZnqMjHZkzCfQ3T9trHIgw5IMEQkvB83gQIYxGZP3q/hQZCQoo2L9qDCsIMOijCoTTmXbJGUZ4dXgOjiQkUjNCK/zejiQkcpo4kKJD2WekbiMesMKR9SSk+EkvMlX40BGgjIuPuCKj8JhBRnJySjcstUrZQMZ6coIb/OSyoEMakYRDs4QRoY4Ce/ySOVARtoyZj1cxoEMZEgoGFa4EgkZ0x6Gwyy+KYuMhGWU7udABjLmcXDFMzKWt1mOsviEFBkJy7gyrCADGcVzDmQgo2jO4bjnDjJii1VkICOWZ0UGMmJ5VmQgI9ZMkYGMWDNFBjJizRQZyIg1U2QgI9ZMkYGMWDNFBjJizRQZyCg98IYMZBQtSpGBjNiiFBnIqDXnQAYy5PLAGzKQUbQWakrGwb/IaDDP3lrNmPjY/RYZ6+dZTcmYxt9fkLF+ntXWPGPRx7MvyFgnz2pzBjqNZ3NEkFFzLdSyjGk8/YKMa6yFty9j3sfeN8iovhaahIxp7B/L/jEyKq6F2tzTVR5/HSOjylpocjKmPvaOkVHeRlOUMY29Y2SUtPfpypjEk2MRkac3kVE05xCLR9RqEzmRxyfIWMqzImMWEx/IuMyzImPZx+4JMpbmHMiYi4mPg5spy5AVB976d+ZOo/HoJPErvtTgOV1N+hjJw1GaMmTxZB9kRGLi48WNpGRIhYuakpcxjQejpGTIqouaeiXDteLj/igRGeLEI6N2THy8HNqWIasupEZGPO6Nbcson3Mgo4KPP8dWZVxurdi7EqnNmPh4PTQmI3YhNTLqx92xMRkiwSOjYR9vBmb2DnhkNBx3TkVE3g4MzPTVjoxOKfnj1MBM3yNjsz7eDfpbm9WQjCAdjN9P+1ubPTJa8nGY9y7P3o4MJ52O385ERI7yHuVZkdFq/HrWozwrMrbg45ezXuTZI2M7MfHxIe9ynhUZ24yfz7qcZ2/z3n598vFVRORj1sE8e2R0In76KiLyKetUnhUZHYofv3Yqzx4ZXfTxOetCnr0dGTaUfM66k2dFBjJiefbI6ER8yjqYZ2/qjvQ9ZdHVPKsdGQ4ZDefZI2ObLLqdZ4+MrbHofJ4VGciI5dnbkdFxJR+z3uXZI6MNFv38D1RkICP2Jx4Zm2XR51Fb7chwyGg4zx4Zm2LR/5m+R0Zj8SEztkdRkYGMWA+9zWc8t8xCLB6fqnZsBRkxFrntp6wrMpBR5+mQyFjNQszLkBUXUvdLRgsz0/e5ubMqqz8dEhnImHvtkVGJhUhqMkrmHMiYY5GkDImcQ4oMZIi44O3IcBtgkbCMq3OO5GXMs0hbhiyeQ4oMZCzk2SNDROQot3mfkvXy7O3IuN6u0qM8vtikZUyGFWQgozjPPlEZvbof6LbyrMhARizP3o4MV4cFMirk2aci4zC3ea/mTeZZkYGM2GK9cRk9fFZBd/Ls7chY+pPDgamnhWwjz4oMZMSaeWsyDgerv3JkVMuzIgMZsWZqR4apJxl2Is+KDGTEmikykBFrpshARumBN2Qgo2hRigxkxBalyEBGbFGKDGTUuqgJGciIzjmQgYziOQcykHHxuYoMZMR6qMhARqyHigxkxHroRCTs30AGMpZlDM61wqKRkZyMyH4OZCBDlvaQIgMZhfs53JMRMpAx/77Lz6XCHYyRkWLNWBxWkIGM2JzDPR4hAxkXP/PzogkpMqgZxVsryEBGDIfbHSEDGdMx5ep+DmSkXTNcyW8i4WCIjGRluOy8dA8pMqgZJe+F50NkJChjqWwUVw73cIwMZMSHFWSkNZqElQQWB5cXQ2QkIsNl/63Yz7Gs5sEYGSnLkJV3aQz/DJCRpozSOYcINSPBeUaNyiEi4eUAGSZllJeNSpXD3TtFRoIyqg4rFz6QkZKMSsPKwhDzaoAMwzPQtXCISHidIyMFGZW3VuY/6O4ZMlKQcZ3KMUvGmxwZvZBReNxkI5Vj9rl3zpBhWMZalWOWm7c5MjooYx0WjeG46Oy7HBkdkTF/HmgncMwSdpghYysymjKxQRyz5B1lyGhBRuMm2sCxAOV9howGZbjBeQvf2v8Kvk/UXVYzzQAAAABJRU5ErkJggg==">
<link rel="icon" type="image/png" href="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAALQAAAC0CAIAAACyr5FlAAAG8UlEQVR42u3dyXLbRhCA4Z6ueUKAtJOTXRUlp+yx4022Ijuy41Xy9gqxREq+Km83OVDiJgwIiCAI9Px9EcUagYPmp57B7qSVCD/cmv3iZm/PvZb461D8fsVmBa9DWZuKzWqvxeUCqzeLt3F7Jy18a26DIL6/1UROkbFiLdyTUW9wzEwgY/MyFsrJ41FHcYSdW6u+QmRsUMaCkt1RV3CEndtVeoyMdmRMe+h2x9vEEXZu1+0xMtqRMX3tHl2fiCLDsAwRCc+HrVaO8N3tNXuMjHZkzL92D8cbrxzI6KMMcRJeDDeLAxk9lXHRoqYPV4PFZnqMjHZkzCfQ3T9trHIgw5IMEQkvB83gQIYxGZP3q/hQZCQoo2L9qDCsIMOijCoTTmXbJGUZ4dXgOjiQkUjNCK/zejiQkcpo4kKJD2WekbiMesMKR9SSk+EkvMlX40BGgjIuPuCKj8JhBRnJySjcstUrZQMZ6coIb/OSyoEMakYRDs4QRoY4Ce/ySOVARtoyZj1cxoEMZEgoGFa4EgkZ0x6Gwyy+KYuMhGWU7udABjLmcXDFMzKWt1mOsviEFBkJy7gyrCADGcVzDmQgo2jO4bjnDjJii1VkICOWZ0UGMmJ5VmQgI9ZMkYGMWDNFBjJizRQZyIg1U2QgI9ZMkYGMWDNFBjJizRQZyCg98IYMZBQtSpGBjNiiFBnIqDXnQAYy5PLAGzKQUbQWakrGwb/IaDDP3lrNmPjY/RYZ6+dZTcmYxt9fkLF+ntXWPGPRx7MvyFgnz2pzBjqNZ3NEkFFzLdSyjGk8/YKMa6yFty9j3sfeN8iovhaahIxp7B/L/jEyKq6F2tzTVR5/HSOjylpocjKmPvaOkVHeRlOUMY29Y2SUtPfpypjEk2MRkac3kVE05xCLR9RqEzmRxyfIWMqzImMWEx/IuMyzImPZx+4JMpbmHMiYi4mPg5spy5AVB976d+ZOo/HoJPErvtTgOV1N+hjJw1GaMmTxZB9kRGLi48WNpGRIhYuakpcxjQejpGTIqouaeiXDteLj/igRGeLEI6N2THy8HNqWIasupEZGPO6Nbcson3Mgo4KPP8dWZVxurdi7EqnNmPh4PTQmI3YhNTLqx92xMRkiwSOjYR9vBmb2DnhkNBx3TkVE3g4MzPTVjoxOKfnj1MBM3yNjsz7eDfpbm9WQjCAdjN9P+1ubPTJa8nGY9y7P3o4MJ52O385ERI7yHuVZkdFq/HrWozwrMrbg45ezXuTZI2M7MfHxIe9ynhUZ24yfz7qcZ2/z3n598vFVRORj1sE8e2R0In76KiLyKetUnhUZHYofv3Yqzx4ZXfTxOetCnr0dGTaUfM66k2dFBjJiefbI6ER8yjqYZ2/qjvQ9ZdHVPKsdGQ4ZDefZI2ObLLqdZ4+MrbHofJ4VGciI5dnbkdFxJR+z3uXZI6MNFv38D1RkICP2Jx4Zm2XR51Fb7chwyGg4zx4Zm2LR/5m+R0Zj8SEztkdRkYGMWA+9zWc8t8xCLB6fqnZsBRkxFrntp6wrMpBR5+mQyFjNQszLkBUXUvdLRgsz0/e5ubMqqz8dEhnImHvtkVGJhUhqMkrmHMiYY5GkDImcQ4oMZIi44O3IcBtgkbCMq3OO5GXMs0hbhiyeQ4oMZCzk2SNDROQot3mfkvXy7O3IuN6u0qM8vtikZUyGFWQgozjPPlEZvbof6LbyrMhARizP3o4MV4cFMirk2aci4zC3ea/mTeZZkYGM2GK9cRk9fFZBd/Ls7chY+pPDgamnhWwjz4oMZMSaeWsyDgerv3JkVMuzIgMZsWZqR4apJxl2Is+KDGTEmikykBFrpshARumBN2Qgo2hRigxkxBalyEBGbFGKDGTUuqgJGciIzjmQgYziOQcykHHxuYoMZMR6qMhARqyHigxkxHroRCTs30AGMpZlDM61wqKRkZyMyH4OZCBDlvaQIgMZhfs53JMRMpAx/77Lz6XCHYyRkWLNWBxWkIGM2JzDPR4hAxkXP/PzogkpMqgZxVsryEBGDIfbHSEDGdMx5ep+DmSkXTNcyW8i4WCIjGRluOy8dA8pMqgZJe+F50NkJChjqWwUVw73cIwMZMSHFWSkNZqElQQWB5cXQ2QkIsNl/63Yz7Gs5sEYGSnLkJV3aQz/DJCRpozSOYcINSPBeUaNyiEi4eUAGSZllJeNSpXD3TtFRoIyqg4rFz6QkZKMSsPKwhDzaoAMwzPQtXCISHidIyMFGZW3VuY/6O4ZMlKQcZ3KMUvGmxwZvZBReNxkI5Vj9rl3zpBhWMZalWOWm7c5MjooYx0WjeG46Oy7HBkdkTF/HmgncMwSdpghYysymjKxQRyz5B1lyGhBRuMm2sCxAOV9howGZbjBeQvf2v8Kvk/UXVYzzQAAAABJRU5ErkJggg==">
<script>(function(){var m=null;try{m=localStorage.getItem("reelcut-mode")}catch(e){}if(m!=="light"&&m!=="dark"){var h=document.documentElement.getAttribute("data-theme");m=(h==="light"||h==="dark")?h:(window.matchMedia&&matchMedia("(prefers-color-scheme: light)").matches?"light":"dark")}document.documentElement.setAttribute("data-mode",m)})();</script>
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,500;12..96,700;12..96,800&family=Inter:wght@400;500;600;700&family=JetBrains+Mono:wght@500&family=Bebas+Neue&family=Pacifico&display=swap">
<style>
/* Layout: one-screen app — blurred top bar (page title · theme switch · account), view area, floating bottom nav.
   Editor = stage / transport / tool rail / multi-track timeline (inspector = bottom sheet on phones, side column on desktop).
   Palette: "after-hours studio" — ink surfaces with a coral→amber sunset accent; light mode is cool paper. */
:root{
  --bg:#0b0c10; --panel:#14161d; --panel-2:#1c1f29; --raise:#232735; --line:rgba(255,255,255,.08); --line-2:rgba(255,255,255,.05);
  --fg:#f2f3f7; --muted:#8e95a8; --stage:#07080b;
  --accent:#ff6a4d; --accent-2:#ffb547; --accent-ink:#ffffff;
  --grad:linear-gradient(135deg,#ff5e62 0%,#ff8a4d 55%,#ffb547 100%);
  --vclip:#3d7bf0; --aclip:#8a5cf0; --tclip:#e0457b; --key:#19c37d; --danger:#ff4d5e; --heart:#ff3d6e;
  --shadow:0 10px 30px rgba(0,0,0,.35); --shadow-sm:0 2px 10px rgba(0,0,0,.25);
  --glass:rgba(11,12,16,.78);
  --f-display:"Bricolage Grotesque","Archivo",system-ui,sans-serif;
  --f-body:"Inter",system-ui,-apple-system,"Segoe UI",sans-serif;
  --f-mono:"JetBrains Mono",ui-monospace,"SF Mono",Menlo,monospace;
  --r:14px;
  color-scheme:dark;
}
:root[data-mode="light"]{
  --bg:#f3f5f9; --panel:#ffffff; --panel-2:#eef1f6; --raise:#e4e8f0; --line:rgba(16,20,32,.10); --line-2:rgba(16,20,32,.06);
  --fg:#10131a; --muted:#5b6376; --stage:#dfe3ea;
  --accent:#ef4f33; --accent-2:#f59e0b;
  --shadow:0 10px 30px rgba(20,30,60,.12); --shadow-sm:0 2px 10px rgba(20,30,60,.08);
  --glass:rgba(243,245,249,.82);
  color-scheme:light;
}
[hidden]{display:none!important}
html{height:100%;height:var(--vh,100dvh);background:var(--bg);padding-top:env(safe-area-inset-top,0px);padding-bottom:env(safe-area-inset-bottom,0px)} /* clears the notch and home bar in the iPhone app and home-screen web app */
html,body{margin:0}
body{height:100%}
body{background:var(--bg);color:var(--fg);font-family:var(--f-body);font-size:16px;overflow:hidden;-webkit-tap-highlight-color:transparent;transition:background .25s,color .25s}
*{box-sizing:border-box}
button{font:inherit;color:inherit;cursor:pointer}
button:focus-visible,input:focus-visible,select:focus-visible,textarea:focus-visible,[role=button]:focus-visible{outline:2px solid var(--accent);outline-offset:2px}
::selection{background:color-mix(in srgb,var(--accent) 35%,transparent)}
#app{height:100%;display:flex;flex-direction:column}

/* ---------- top bar ---------- */
header{flex:none;display:flex;align-items:center;gap:12px;min-height:58px;padding:8px max(16px,env(safe-area-inset-left,0px)) 8px max(16px,env(safe-area-inset-left,0px));background:var(--glass);backdrop-filter:blur(16px) saturate(1.4);-webkit-backdrop-filter:blur(16px) saturate(1.4);border-bottom:1px solid var(--line-2);position:relative;z-index:30}
.htitle{font-family:var(--f-display);font-weight:800;font-size:23px;letter-spacing:-.02em;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
.hback{border:0;background:var(--panel-2);width:36px;height:36px;border-radius:12px;display:grid;place-items:center;flex:none}
.hback svg{width:20px;height:20px}
.hsp{flex:1}
.mechip{border:0;background:none;padding:0;display:flex;align-items:center;gap:8px;font-weight:600;font-size:15px;min-width:0;flex:none}
.mechip>span:not(.av){overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:110px}
@media (max-width:420px){.mechip>span:not(.av){display:none}}
/* theme switch: rounded track, a dot at each end, sliding knob */
.mode{position:relative;width:64px;height:34px;border-radius:999px;border:1px solid var(--line);flex:none;padding:0;overflow:hidden;
  background:linear-gradient(180deg,#1b1f3a,#2d2556);box-shadow:inset 0 2px 6px rgba(0,0,0,.45);transition:background .35s}
:root[data-mode="light"] .mode{background:linear-gradient(180deg,#bfe3ff,#ffe2b8);box-shadow:inset 0 2px 6px rgba(40,60,110,.18)}
.mode .dot{position:absolute;top:50%;width:7px;height:7px;margin-top:-3.5px;border-radius:50%;background:rgba(255,255,255,.75);transition:opacity .3s}
.mode .dot.l{left:12px}.mode .dot.r{right:12px}
:root[data-mode="light"] .mode .dot{background:rgba(40,50,80,.45)}
.mode .knob{position:absolute;top:3px;left:3px;width:26px;height:26px;border-radius:50%;display:grid;place-items:center;
  background:linear-gradient(145deg,#ffffff,#dfe4ee);box-shadow:0 3px 8px rgba(0,0,0,.35);transition:transform .35s cubic-bezier(.5,1.6,.4,1);transform:translateX(30px)}
:root[data-mode="light"] .mode .knob{transform:translateX(0);background:linear-gradient(145deg,#fff6d8,#ffd166)}
.mode .knob svg{width:15px;height:15px;color:#3b3f6b}
:root[data-mode="light"] .mode .knob svg{color:#b45309}
.mode .knob .sun{display:none}:root[data-mode="light"] .mode .knob .sun{display:block}:root[data-mode="light"] .mode .knob .moon{display:none}
:root:not([data-mode="light"]) .mode .dot.r{opacity:0}
:root[data-mode="light"] .mode .dot.l{opacity:0}

/* ---------- buttons ---------- */
.btn{border:1px solid var(--line);background:var(--panel-2);border-radius:12px;padding:9px 14px;font-weight:600;font-size:15px;display:inline-flex;align-items:center;justify-content:center;gap:7px;transition:transform .12s,filter .15s,background .15s}
.btn:hover{filter:brightness(1.06)}
.btn:active{transform:scale(.97)}
.btn.primary{background:var(--grad);color:#fff;border-color:transparent;box-shadow:0 6px 18px color-mix(in srgb,var(--accent) 35%,transparent)}
.btn.ghost{background:none}
.btn.danger{color:var(--danger)}
.btn:disabled{opacity:.45;cursor:default;transform:none}
.btn svg{width:18px;height:18px}
.linkbtn{border:0;background:none;padding:0;color:var(--accent);font-weight:600;font-size:15px}
main{flex:1;min-height:0;position:relative}
.view{position:absolute;inset:0}
.view:not([hidden]){animation:viewIn .22s ease}
@keyframes viewIn{from{opacity:0;transform:translateY(6px)}to{opacity:1;transform:none}}

/* ---------- editor ---------- */
#edit{display:grid;grid-template-columns:minmax(0,1fr);grid-template-rows:minmax(150px,1fr) auto auto minmax(160px,36%);grid-template-areas:"preview" "transport" "tools" "tl";overflow:hidden}
@media (min-width:900px){#edit{grid-template-columns:minmax(0,1fr) 340px;grid-template-rows:minmax(200px,1fr) auto auto minmax(190px,34%);grid-template-areas:"preview insp" "transport insp" "tools tools" "tl tl"}}
.preview{grid-area:preview;display:flex;align-items:center;justify-content:center;padding:12px;min-height:0;min-width:0;overflow:hidden;background:radial-gradient(ellipse at 50% 35%,color-mix(in srgb,var(--stage) 70%,var(--panel-2)),var(--stage) 75%);position:relative}
#cv{display:block;background:#000;border-radius:6px;box-shadow:0 18px 50px rgba(0,0,0,.45);touch-action:none}
.picking #cv{cursor:crosshair;outline:2px dashed var(--key);outline-offset:3px}
.pickhint{position:absolute;top:12px;left:50%;transform:translateX(-50%);background:var(--key);color:#03140c;font-weight:600;font-size:14px;padding:6px 12px;border-radius:999px}
.start{position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:12px;text-align:center;padding:20px}
.start .ico{width:64px;height:64px;border-radius:20px;background:var(--grad);display:grid;place-items:center;color:#fff;box-shadow:0 10px 30px color-mix(in srgb,var(--accent) 40%,transparent)}
.start .ico svg{width:30px;height:30px}
.start h2{margin:0;font-family:var(--f-display);font-size:26px;letter-spacing:-.02em}
.start p{margin:0;color:var(--muted);font-size:15px;max-width:32ch;line-height:1.5}
.transport{grid-area:transport;display:flex;align-items:center;gap:10px;padding:8px 14px;border-top:1px solid var(--line-2);background:var(--panel)}
.tc{font-family:var(--f-mono);font-size:14px;font-variant-numeric:tabular-nums;color:var(--muted)}
.tc b{color:var(--fg);font-weight:500}
.play{width:44px;height:44px;border-radius:50%;border:0;background:var(--grad);color:#fff;display:grid;place-items:center;flex:none;box-shadow:0 4px 14px color-mix(in srgb,var(--accent) 40%,transparent)}
.icon-btn{width:38px;height:38px;border-radius:11px;border:1px solid var(--line);background:var(--panel-2);display:grid;place-items:center;flex:none}
.icon-btn:disabled{opacity:.4}
.transport .sp{flex:1}
select{background:var(--panel-2);color:var(--fg);border:1px solid var(--line);border-radius:11px;padding:8px 10px;font:inherit;font-size:14px}
.tools{grid-area:tools;display:flex;gap:2px;overflow-x:auto;padding:6px 10px;border-top:1px solid var(--line-2);background:var(--panel);scrollbar-width:none}
.tools::-webkit-scrollbar{display:none}
.tool{flex:none;border:0;background:none;display:flex;flex-direction:column;align-items:center;gap:5px;padding:7px 8px;border-radius:12px;min-width:74px;font-size:13px;font-weight:500;color:var(--muted);transition:background .15s}
.tool .ti{width:38px;height:38px;border-radius:12px;background:var(--panel-2);display:grid;place-items:center}
.tool svg{width:21px;height:21px;color:var(--fg)}
.tool:hover .ti{background:var(--raise)}
.tool.key svg{color:var(--key)}
.tool.warn svg{color:var(--danger)}
.tool.txt svg{color:var(--tclip)}
.tool.fx svg{color:var(--accent-2)}
.tools .div{flex:none;width:1px;background:var(--line);margin:10px 4px}
.tl{grid-area:tl;display:flex;flex-direction:column;min-height:0;border-top:1px solid var(--line-2);background:var(--bg)}
.tl-scroll{flex:1;overflow:auto;position:relative;overscroll-behavior:contain}
.tl-inner{position:relative;min-width:100%}
.row{display:flex;position:relative;border-bottom:1px solid var(--line-2)}
.lbl{position:sticky;left:0;z-index:4;width:48px;flex:none;background:var(--panel);border-right:1px solid var(--line);display:flex;flex-direction:column;align-items:center;justify-content:center;font-family:var(--f-mono);font-size:12px;color:var(--muted);gap:2px}
.lbl svg{width:15px;height:15px}
.lane{position:relative;flex:1}
.row.v .lane{height:56px}
.row.a .lane{height:44px;background:repeating-linear-gradient(90deg,transparent 0 3px,color-mix(in srgb,var(--aclip) 5%,transparent) 3px 4px)}
.ruler{position:sticky;top:0;z-index:5;height:26px;display:flex;background:var(--panel);border-bottom:1px solid var(--line)}
.ruler .lbl{z-index:6;font-size:11px}
.ruler .lane{height:26px;touch-action:none;cursor:ew-resize}
.tick{position:absolute;top:0;bottom:0;border-left:1px solid var(--line);font-family:var(--f-mono);font-size:11px;color:var(--muted);padding:3px 0 0 4px;font-variant-numeric:tabular-nums}
.tick.minor{top:18px;padding:0}
.clip{position:absolute;top:6px;bottom:6px;border-radius:9px;background:var(--vclip);overflow:hidden;touch-action:none;cursor:grab;display:flex;align-items:center;padding:0 13px;font-size:13px;font-weight:600;color:#fff;border:1px solid rgba(255,255,255,.18);user-select:none;-webkit-user-select:none;box-shadow:0 2px 8px rgba(0,0,0,.2)}
.clip.a{background:var(--aclip)}
.clip.t{background:var(--tclip)}
.clip.k{background:linear-gradient(180deg,var(--vclip) 0 72%,var(--key) 72%)}
.clip.fx::before{content:"";position:absolute;right:6px;bottom:5px;width:7px;height:7px;border-radius:50%;background:var(--accent-2)}
.clip .nm{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;pointer-events:none}
.clip .vol{position:absolute;right:13px;top:3px;font-family:var(--f-mono);font-size:10px;opacity:.85;pointer-events:none}
.clip .h{position:absolute;top:0;bottom:0;width:13px;display:none;background:var(--accent-2);cursor:ew-resize}
.clip .h::after{content:"";position:absolute;left:5.5px;top:32%;bottom:32%;width:2px;background:#3a2500;border-radius:1px}
.clip .h.l{left:0}.clip .h.r{right:0}
.clip.sel{outline:2px solid var(--accent-2);outline-offset:-1px;z-index:2}
.clip.sel .h{display:block}
.clip.muted{opacity:.55}
.playhead{position:absolute;top:0;bottom:0;width:2px;margin-left:-1px;background:var(--accent);z-index:7;pointer-events:none;box-shadow:0 0 8px color-mix(in srgb,var(--accent) 60%,transparent)}
.playhead::before{content:"";position:absolute;top:0;left:-6px;border:7px solid transparent;border-top:9px solid var(--accent);border-bottom:0}
.tl-foot{display:flex;align-items:center;gap:6px;padding:5px 10px;border-top:1px solid var(--line-2);background:var(--panel);font-size:13px;color:var(--muted)}
.tl-foot .sp{flex:1}
.mini{border:1px solid var(--line);background:var(--panel-2);border-radius:8px;padding:4px 10px;font-size:14px;font-weight:700}
.insp{grid-area:insp;background:var(--panel);border-left:1px solid var(--line-2);overflow-y:auto;padding:16px 18px;display:flex;flex-direction:column;gap:16px}
.insp h3{margin:0;font-family:var(--f-display);font-size:19px;font-weight:700;letter-spacing:-.01em}
.insp .sub{font-size:14px;color:var(--muted);margin-top:3px;word-break:break-word}
.insp .grp{display:flex;flex-direction:column;gap:11px;padding-top:14px;border-top:1px solid var(--line)}
.insp .gt{font-size:12.5px;font-weight:700;letter-spacing:.09em;text-transform:uppercase;color:var(--muted);display:flex;align-items:center;justify-content:space-between}
.insp textarea{background:var(--panel-2);border:1px solid var(--line);color:var(--fg);border-radius:10px;padding:10px;font:inherit;font-size:16px;resize:vertical;min-height:64px}
.field{display:grid;grid-template-columns:88px 1fr 52px;align-items:center;gap:8px;font-size:14.5px}
.field output{font-family:var(--f-mono);font-size:13px;text-align:right;color:var(--muted);font-variant-numeric:tabular-nums}
input[type=range]{width:100%;accent-color:var(--accent)}
.seg{display:flex;background:var(--panel-2);border-radius:11px;padding:3px;gap:3px;flex-wrap:wrap}
.seg button{flex:1;border:0;background:none;padding:7px 8px;border-radius:8px;font-size:14px;font-weight:600;color:var(--muted);white-space:nowrap}
.seg button.on{background:var(--panel);color:var(--fg);box-shadow:var(--shadow-sm)}
.fxgrid{display:grid;grid-template-columns:repeat(4,1fr);gap:8px}
.fxb{border:2px solid transparent;background:none;padding:0;display:flex;flex-direction:column;align-items:center;gap:4px;font-size:12.5px;font-weight:600;color:var(--muted)}
.fxb i{width:100%;aspect-ratio:1;border-radius:10px;background:linear-gradient(135deg,#ff8a4d,#3d7bf0 60%,#19c37d);display:block}
.fxb.on{color:var(--fg)}
.fxb.on i{outline:2px solid var(--accent);outline-offset:2px}
.switch{position:relative;width:44px;height:26px;border-radius:999px;border:0;background:var(--raise);flex:none}
.switch::after{content:"";position:absolute;top:3px;left:3px;width:20px;height:20px;border-radius:50%;background:#fff;box-shadow:0 1px 4px rgba(0,0,0,.3);transition:left .18s}
.switch[aria-checked="true"]{background:var(--key)}
.switch[aria-checked="true"]::after{left:21px}
.swatches{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
.sw{width:30px;height:30px;border-radius:50%;border:2px solid var(--line)}
.sw.on{border-color:var(--fg);box-shadow:0 0 0 2px var(--panel) inset}
.bgbox{display:flex;align-items:center;gap:10px;padding:10px;border:1px dashed var(--line);border-radius:12px;font-size:14px;flex-wrap:wrap}
.bgbox .bn{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--muted)}
.empty{color:var(--muted);font-size:15px;line-height:1.5}
.sheet-close{display:none}
@media (max-width:899px){
  .insp{position:absolute;left:0;right:0;bottom:0;max-height:62%;z-index:20;border-left:0;border-top:1px solid var(--line);border-radius:20px 20px 0 0;box-shadow:0 -14px 40px rgba(0,0,0,.35);transform:translateY(105%);transition:transform .25s cubic-bezier(.2,.9,.3,1)}
  .insp::before{content:"";align-self:center;width:40px;height:5px;border-radius:3px;background:var(--line);margin:-6px 0 -4px;flex:none}
  .insp.open{transform:none}
  .sheet-close{display:inline-flex}
}

/* ---------- modal + sheet ---------- */
.modal{position:fixed;inset:0;z-index:50;background:rgba(5,7,12,.6);backdrop-filter:blur(6px);-webkit-backdrop-filter:blur(6px);display:flex;align-items:center;justify-content:center;padding:16px;animation:fadeIn .18s ease}
@keyframes fadeIn{from{opacity:0}}
.card{background:var(--panel);border:1px solid var(--line);border-radius:20px;width:100%;max-width:440px;max-height:100%;overflow-y:auto;padding:20px;display:flex;flex-direction:column;gap:14px;box-shadow:var(--shadow);animation:pop .22s cubic-bezier(.3,1.3,.5,1)}
@keyframes pop{from{transform:scale(.96);opacity:0}}
.card h2{margin:0;font-family:var(--f-display);font-size:24px;font-weight:800;letter-spacing:-.02em;text-wrap:balance}
.card p{margin:0;color:var(--muted);font-size:15px;line-height:1.5}
.card video{width:100%;max-height:40vh;background:#000;border-radius:12px;object-fit:contain}
.card .btn{justify-content:center}
.modal.sheet{align-items:flex-end;padding:0}
.modal.sheet .card{max-width:560px;border-radius:22px 22px 0 0;max-height:78%;animation:up .25s cubic-bezier(.2,.9,.3,1);padding-bottom:calc(20px + env(safe-area-inset-bottom,0px))}
@keyframes up{from{transform:translateY(40%);opacity:.4}}
.bar{height:8px;border-radius:4px;background:var(--panel-2);overflow:hidden}
.bar i{display:block;height:100%;width:0;background:var(--grad)}
.rec{display:flex;align-items:center;gap:8px;font-family:var(--f-mono);font-size:14px}
.rec::before{content:"";width:10px;height:10px;border-radius:50%;background:var(--danger);animation:blink 1s steps(2) infinite}
@keyframes blink{50%{opacity:.2}}
.ask{background:var(--panel-2);border-radius:16px;padding:14px;display:flex;flex-direction:column;gap:11px}
.ask b{font-size:16px}
.ask input,.field-in{background:var(--panel);border:1px solid var(--line);color:var(--fg);border-radius:11px;padding:11px 12px;font:inherit;font-size:16px;width:100%}
.row-btns{display:flex;gap:8px;flex-wrap:wrap}
.row-btns .btn{flex:1}
.err{color:var(--danger);font-size:14px}
.kind{display:grid;grid-template-columns:1fr 1fr;gap:8px}
.kind button{border:1px solid var(--line);background:var(--panel);border-radius:14px;padding:11px 12px;text-align:left;display:flex;flex-direction:column;gap:4px;transition:border-color .15s}
.kind button svg{width:24px;height:24px;color:var(--accent)}
.kind button[aria-checked="true"]{border-color:var(--accent);box-shadow:0 0 0 1px var(--accent) inset}
.kind b{font-size:16px}
.kind span{font-size:13.5px;color:var(--muted);line-height:1.35}
#toast{position:fixed;left:50%;bottom:calc(96px + env(safe-area-inset-bottom,0px));transform:translateX(-50%);background:var(--fg);color:var(--bg);padding:11px 18px;border-radius:999px;font-size:15px;font-weight:600;z-index:60;max-width:calc(100% - 32px);text-align:center;pointer-events:none;box-shadow:var(--shadow);animation:toastIn .25s cubic-bezier(.3,1.4,.5,1)}
@keyframes toastIn{from{transform:translate(-50%,12px);opacity:0}}

/* ---------- bottom nav ---------- */
#nav{flex:none;display:flex;justify-content:center;gap:2px;background:var(--glass);backdrop-filter:blur(16px) saturate(1.4);-webkit-backdrop-filter:blur(16px) saturate(1.4);border-top:1px solid var(--line-2);padding:6px 8px 6px;position:relative;z-index:30}
.nb{flex:1;max-width:104px;border:0;background:none;display:flex;flex-direction:column;align-items:center;justify-content:flex-end;gap:4px;padding:6px 0 4px;font-size:12.5px;font-weight:600;color:var(--muted);position:relative;transition:color .15s}
.nb svg{width:25px;height:25px}
.nb[aria-current="page"]{color:var(--fg)}
.nb[aria-current="page"]:not(.create)::after{content:"";position:absolute;top:-6px;left:30%;right:30%;height:3px;border-radius:0 0 3px 3px;background:var(--grad)}
.nbwrap{flex:1;max-width:110px;display:flex;flex-direction:column;align-items:center;gap:4px}
.nbwrap .nb{max-width:none;width:100%}
.nbwrap.editing .nb.create>span:last-child{display:none}
.navexp{padding:6px 14px;font-size:14px;border-radius:11px;gap:5px;white-space:nowrap;animation:pop .22s cubic-bezier(.3,1.3,.5,1)}
.navexp svg{width:16px;height:16px}
.nb.create .plus{width:54px;height:36px;border-radius:13px;background:var(--grad);color:#fff;display:grid;place-items:center;box-shadow:0 6px 16px color-mix(in srgb,var(--accent) 40%,transparent);transition:transform .15s}
.nb.create:active .plus{transform:scale(.94)}
.nb.create .plus svg{width:22px;height:22px}

/* ---------- pages ---------- */
.page{overflow-y:auto;padding-block:16px 36px;padding-left:max(16px,env(safe-area-inset-left,0px));padding-right:max(16px,env(safe-area-inset-right,0px))}
.page-in{max-width:1180px;margin:0 auto;display:flex;flex-direction:column;gap:18px}
.hero-h{display:flex;flex-direction:column;gap:4px}
.hero-h h1{margin:0;font-family:var(--f-display);font-size:30px;font-weight:800;letter-spacing:-.03em;line-height:1.1;text-wrap:balance}
.hero-h h1 em{font-style:normal;background:var(--grad);-webkit-background-clip:text;background-clip:text;color:transparent}
.hero-h p{margin:0;color:var(--muted);font-size:15px}
.search{display:flex;align-items:center;gap:10px;background:var(--panel);border:1px solid var(--line);border-radius:14px;padding:0 14px;box-shadow:var(--shadow-sm)}
.search svg{width:20px;height:20px;color:var(--muted);flex:none}
.search input{flex:1;min-width:0;border:0;background:none;color:var(--fg);font:inherit;font-size:16px;padding:12px 0}
.search input:focus{outline:none}
.search:focus-within{border-color:var(--accent)}
.chips{display:flex;gap:8px;overflow-x:auto;scrollbar-width:none;padding-bottom:2px}
.chips::-webkit-scrollbar{display:none}
.chip{flex:none;border:1px solid var(--line);background:var(--panel);border-radius:999px;padding:8px 15px;font-size:14.5px;font-weight:600;color:var(--muted);transition:all .15s}
.chip.on{background:var(--fg);color:var(--bg);border-color:var(--fg)}
.sec-h{font-family:var(--f-display);font-size:22px;font-weight:800;letter-spacing:-.02em;margin:6px 0 0;display:flex;align-items:center;gap:9px}
.sec-h svg{width:24px;height:24px;color:var(--accent)}
.sec-h small{font-family:var(--f-body);font-size:14px;font-weight:500;color:var(--muted);letter-spacing:0}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(160px,1fr));gap:22px 14px}
@media (max-width:440px){.grid{grid-template-columns:1fr 1fr;gap:18px 10px}}
.grid.wide{grid-template-columns:repeat(auto-fill,minmax(280px,1fr))}
@media (max-width:440px){.grid.wide{grid-template-columns:1fr}}
.shelf{display:flex;gap:14px;overflow-x:auto;padding-bottom:8px;scrollbar-width:thin;overscroll-behavior-x:contain;scroll-snap-type:x proximity}
.shelf>*{scroll-snap-align:start;flex:none;width:158px}
.shelf>.vcard.w{width:280px}
.vcard{border:0;background:none;padding:0;text-align:left;display:flex;flex-direction:column;gap:10px;min-width:0;position:relative;cursor:pointer}
.thumb{aspect-ratio:9/16;width:100%;max-width:100%;border-radius:var(--r);overflow:hidden;background:#000;position:relative;box-shadow:var(--shadow-sm);transition:transform .2s cubic-bezier(.3,1.3,.5,1),box-shadow .2s}
.thumb.wide{aspect-ratio:16/9}
.vcard:hover .thumb{transform:translateY(-3px);box-shadow:var(--shadow)}
.thumb img,.thumb video{width:100%;height:100%;object-fit:contain;display:block;pointer-events:none;position:absolute;inset:0}
.thumb .hov{opacity:0;transition:opacity .25s}
.thumb .hov.on{opacity:1}
.dur{position:absolute;right:7px;bottom:7px;background:rgba(0,0,0,.72);color:#fff;font-family:var(--f-mono);font-size:12px;padding:2px 6px;border-radius:6px;font-variant-numeric:tabular-nums}
.tag{position:absolute;left:7px;top:7px;font-size:11.5px;font-weight:800;padding:3px 7px;border-radius:6px;letter-spacing:.05em;color:#fff;background:var(--grad)}
.tag.new{background:#2f6fe0}
.badge{position:absolute;left:7px;bottom:7px;background:rgba(0,0,0,.72);color:#fff;font-size:11.5px;font-weight:700;padding:2px 7px;border-radius:6px;letter-spacing:.04em}
.cinfo{display:flex;gap:10px;min-width:0}
.cinfo>div{min-width:0}
.ct{font-weight:600;font-size:15.5px;line-height:1.3;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;word-break:break-word}
.cm{font-size:13.5px;color:var(--muted);margin-top:3px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.cm .who{cursor:pointer}
.cm .who:hover{color:var(--fg)}
.vdel{position:absolute;top:7px;right:7px;width:34px;height:34px;border-radius:50%;border:0;background:rgba(0,0,0,.62);color:#fff;display:grid;place-items:center;z-index:2}
.vdel.arm{background:var(--danger)}
.vdel svg{width:17px;height:17px}
.av{border-radius:50%;display:grid;place-items:center;font-family:var(--f-display);font-weight:800;color:#141720;flex:none;text-transform:uppercase;line-height:1;cursor:pointer;box-shadow:0 0 0 2px var(--bg)}
.center-state{height:100%;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:12px;text-align:center;padding:24px;color:var(--muted)}
.center-state h2{margin:0;font-family:var(--f-display);color:var(--fg);font-size:25px;letter-spacing:-.02em}
.center-state p{margin:0;max-width:36ch;line-height:1.5;font-size:15.5px}
.center-state .ico{width:64px;height:64px;border-radius:20px;background:var(--panel-2);display:grid;place-items:center;color:var(--accent)}
.center-state .ico svg{width:30px;height:30px}
.spinner{width:30px;height:30px;border-radius:50%;border:3px solid var(--line);border-top-color:var(--accent);animation:spin .8s linear infinite}
@keyframes spin{to{transform:rotate(360deg)}}

/* profile */
.prof{position:relative;border-radius:22px;overflow:hidden;background:var(--panel);border:1px solid var(--line-2);box-shadow:var(--shadow-sm)}
.prof .banner{height:96px;background:var(--grad);opacity:.9}
.prof .pbody{position:relative;padding:0 18px 18px;display:flex;flex-direction:column;gap:10px;margin-top:-38px}
.prof .ptop{display:flex;align-items:flex-end;gap:14px;flex-wrap:wrap}
.prof .ptop .av{box-shadow:0 0 0 4px var(--panel)}
.prof h1{margin:0;font-family:var(--f-display);font-size:26px;letter-spacing:-.02em}
.prof .h{color:var(--muted);font-size:15px}
.prof .bio{font-size:15px;line-height:1.5;max-width:60ch;white-space:pre-wrap;word-break:break-word}
.stats{display:flex;gap:20px;font-size:14.5px;color:var(--muted);flex-wrap:wrap}
.stats b{color:var(--fg);font-family:var(--f-display);font-size:19px;font-weight:800;margin-right:5px}
.follow{min-width:110px}
.follow.on{background:var(--panel-2);color:var(--fg);box-shadow:none;border-color:var(--line)}

/* auth */
#auth{overflow-y:auto;display:flex;padding:24px 16px;background:radial-gradient(circle at 20% 0%,color-mix(in srgb,var(--accent) 16%,transparent),transparent 50%),radial-gradient(circle at 100% 100%,color-mix(in srgb,var(--accent-2) 12%,transparent),transparent 45%),var(--bg)}
.authcard{margin:auto;width:100%;max-width:400px;display:flex;flex-direction:column;gap:16px}
.authcard h1{margin:0;font-family:var(--f-display);font-size:32px;font-weight:800;letter-spacing:-.03em;text-wrap:balance}
.authcard p{margin:0;color:var(--muted);font-size:16px;line-height:1.5}
.authcard label{display:flex;flex-direction:column;gap:7px;font-size:15px;font-weight:600}
.authcard input:not([type=radio]){background:var(--panel);border:1px solid var(--line);color:var(--fg);border-radius:12px;padding:12px 13px;font:inherit;font-size:17px}
.authcard .hint{font-weight:400;color:var(--muted);font-size:14px}
.authcard .btn{padding:13px;font-size:17px}
.handle-in{display:flex;align-items:center;background:var(--panel);border:1px solid var(--line);border-radius:12px;padding-left:13px}
.handle-in span{color:var(--muted);font-size:17px}
.handle-in input{border:0!important;background:none!important;flex:1;min-width:0;padding-left:2px!important}
.handle-in.pw{padding-left:0}
.showpw{border:0;background:none;color:var(--muted);font-size:14px;font-weight:600;padding:0 13px}
.colors{display:flex;gap:10px;flex-wrap:wrap}
.colors button{width:36px;height:36px;border-radius:50%;border:2px solid transparent}
.colors button.on{border-color:var(--fg);box-shadow:0 0 0 2px var(--bg) inset}
.preview-av{display:flex;align-items:center;gap:12px;padding:12px;border-radius:14px;background:var(--panel)}
.preview-av b{display:block;font-size:17px}
.preview-av span{color:var(--muted);font-size:15px}
.welcome-mark{width:76px;height:76px;border-radius:24px;background:var(--grad);display:grid;place-items:center;color:#fff;box-shadow:0 14px 34px color-mix(in srgb,var(--accent) 40%,transparent)}
.welcome-mark svg{width:36px;height:36px}
.optin{border:1px solid var(--line);border-radius:14px;padding:13px;margin:0;display:flex;flex-direction:column;gap:11px;background:var(--panel)}
.optin legend{font-size:15px;font-weight:600;padding:0 4px}
.authcard label.radio{flex-direction:row;align-items:flex-start;gap:10px;font-weight:400;font-size:15.5px;line-height:1.4}
.authcard label.radio a{color:var(--accent);font-weight:600}
.radio input{accent-color:var(--accent);width:19px;height:19px;margin:1px 0 0;flex:none}
.acrow{display:flex;align-items:center;justify-content:space-between;gap:12px;font-size:16px}
.acrow span{color:var(--muted)}
.acrow b{font-weight:600;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.card textarea{background:var(--panel-2);border:1px solid var(--line);color:var(--fg);border-radius:11px;padding:11px;font:inherit;font-size:16px;resize:vertical;min-height:80px}
.card label{display:flex;flex-direction:column;gap:6px;font-size:15px;font-weight:600}

/* ---------- Scrolls ---------- */
#scrolls{background:#000}
.feed{height:100%;overflow-y:auto;scroll-snap-type:y mandatory;overscroll-behavior:contain;scrollbar-width:none}
.feed::-webkit-scrollbar{display:none}
.feed .center-state{background:var(--bg)}
.reel{height:100%;scroll-snap-align:start;scroll-snap-stop:always;display:flex;justify-content:center;align-items:center}
.frame{position:relative;height:100%;aspect-ratio:9/16;max-width:100%;background:#000;overflow:hidden}
@media (min-width:600px){.frame{height:calc(100% - 28px);border-radius:18px}}
.frame video{width:100%;height:100%;object-fit:contain;display:block;background:#000}
.meta{position:absolute;left:0;right:70px;bottom:0;padding:60px 16px 18px;background:linear-gradient(transparent,rgba(0,0,0,.8));pointer-events:none;display:flex;flex-direction:column;gap:6px;color:#fff}
.meta .who{font-weight:700;font-size:16px;display:flex;align-items:center;gap:9px;pointer-events:auto;cursor:pointer;align-self:flex-start}
.meta .ttl{font-size:16px;line-height:1.4;text-wrap:balance;word-break:break-word}
.meta .when{font-family:var(--f-mono);font-size:12.5px;opacity:.75}
.meta .fbtn{pointer-events:auto;border:1px solid rgba(255,255,255,.6);background:none;color:#fff;border-radius:8px;padding:3px 10px;font-size:13px;font-weight:700}
.meta .fbtn.on{background:rgba(255,255,255,.18);border-color:transparent}
.side{position:absolute;right:10px;bottom:22px;display:flex;flex-direction:column;gap:16px;align-items:center;z-index:2}
.side button{border:0;background:none;color:#fff;display:flex;flex-direction:column;align-items:center;gap:4px;padding:0}
.side button i{width:48px;height:48px;border-radius:50%;background:rgba(255,255,255,.14);display:grid;place-items:center;backdrop-filter:blur(8px);-webkit-backdrop-filter:blur(8px);transition:transform .15s}
.side button:active i{transform:scale(.9)}
.side button small{font-size:12.5px;font-weight:700;font-family:var(--f-mono);text-shadow:0 1px 3px rgba(0,0,0,.6)}
.side svg{width:24px;height:24px}
.side .likebtn.on i{color:var(--heart)}
.side .likebtn.on svg{fill:currentColor}
.side .del i{background:rgba(255,77,94,.25)}
.side .del.arm i{background:var(--danger)}
.pz{position:absolute;inset:0;display:grid;place-items:center;pointer-events:none}
.pz span{width:72px;height:72px;border-radius:50%;background:rgba(0,0,0,.45);display:grid;place-items:center;color:#fff;backdrop-filter:blur(6px)}
.prog{position:absolute;left:0;right:0;bottom:0;height:3px;background:rgba(255,255,255,.15);z-index:3}
.prog i{display:block;height:100%;width:0;background:var(--grad)}
.burst{position:absolute;width:110px;height:110px;margin:-55px 0 0 -55px;color:var(--heart);pointer-events:none;animation:burst .8s ease-out forwards;z-index:4}
.burst svg{width:100%;height:100%;fill:currentColor;filter:drop-shadow(0 6px 18px rgba(255,61,110,.6))}
@keyframes burst{0%{transform:scale(.3) rotate(-12deg);opacity:0}25%{transform:scale(1.15) rotate(4deg);opacity:1}60%{transform:scale(1) rotate(0)}100%{transform:scale(1.4) translateY(-30px);opacity:0}}

/* ---------- watch page ---------- */
.player{position:relative;max-width:100%;background:#000;border-radius:18px;overflow:hidden;margin:0 auto;box-shadow:var(--shadow)}
.player video{position:absolute;inset:0;width:100%;height:100%;object-fit:contain;background:#000}
.pctl{position:absolute;left:0;right:0;bottom:0;display:flex;align-items:center;gap:8px;padding:10px 12px;background:linear-gradient(transparent,rgba(0,0,0,.78));color:#fff}
.pctl input{flex:1;min-width:0}
.pctl button{border:0;background:none;color:#fff;width:40px;height:40px;display:grid;place-items:center;flex:none}
.pctl .tc2{font-family:var(--f-mono);font-size:13.5px;font-variant-numeric:tabular-nums;white-space:nowrap}
.pctl .spd{font-family:var(--f-mono);font-size:13px;font-weight:700;width:auto;padding:0 6px}
.wt-info{display:flex;flex-direction:column;gap:14px}
.wt-info h1{margin:0;font-family:var(--f-display);font-size:26px;font-weight:800;letter-spacing:-.02em;text-wrap:balance;word-break:break-word}
.wt-row{display:flex;align-items:center;gap:10px;flex-wrap:wrap}
.wt-who{display:flex;align-items:center;gap:11px;min-width:0;cursor:pointer}
.wt-who b{display:block;font-size:17px}
.wt-who span{color:var(--muted);font-size:14.5px}
.pill{border:1px solid var(--line);background:var(--panel);border-radius:999px;padding:9px 15px;display:inline-flex;gap:7px;align-items:center;font-weight:600;font-size:15px;transition:transform .12s}
.pill:active{transform:scale(.96)}
.pill svg{width:20px;height:20px}
.pill.on{color:var(--heart)}
.pill.on svg{fill:currentColor}
.pill.arm{background:var(--danger);color:#fff}
.wt-cols{display:grid;gap:26px}
@media (min-width:1000px){.wt-cols{grid-template-columns:minmax(0,1fr) 340px;align-items:start}}
.wt-more{display:flex;flex-direction:column;gap:14px}
.wt-more .grid.wide{grid-template-columns:1fr}

/* comments */
.cmts{display:flex;flex-direction:column;gap:14px}
.cmt-form{display:flex;gap:10px;align-items:center}
.cmt-form input{flex:1;min-width:0;background:var(--panel);border:1px solid var(--line);color:var(--fg);border-radius:999px;padding:11px 16px;font:inherit;font-size:16px}
.cmt-form .btn{border-radius:999px}
.cmt{display:flex;gap:11px;align-items:flex-start}
.cmt .cb{min-width:0;flex:1}
.cmt .cn{font-size:14px;font-weight:700}
.cmt .cn span{font-weight:500;color:var(--muted);margin-left:6px}
.cmt .ctx{font-size:15.5px;line-height:1.45;margin-top:2px;word-break:break-word;white-space:pre-wrap}
.cmt .cdel{border:0;background:none;color:var(--muted);font-size:13px;font-weight:600;padding:2px 0}
@media (prefers-reduced-motion:reduce){*,*::before,*::after{animation:none!important;transition:none!important}}
/* folders */
.crumbs{display:flex;flex-wrap:wrap;align-items:center;gap:4px;color:var(--muted);font-size:14.5px}
.crumbs button{border:0;background:none;padding:2px 4px;color:var(--muted);font-weight:600;border-radius:6px}
.crumbs button:last-child{color:var(--fg)}
.lib-head{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap}
.lib-head h1{margin:0;font-family:var(--f-display);font-size:30px;font-weight:800;letter-spacing:-.03em;word-break:break-word}
.lib-head .row-btns .btn{flex:none}
.ftiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(170px,1fr));gap:12px}
@media (max-width:440px){.ftiles{grid-template-columns:1fr 1fr}}
.ftile{border:1px solid var(--line-2);background:var(--panel);border-radius:16px;padding:14px;text-align:left;display:flex;flex-direction:column;gap:6px;min-width:0;box-shadow:var(--shadow-sm);transition:transform .15s}
.ftile:hover{transform:translateY(-2px)}
.ftile .fi{width:40px;height:40px;border-radius:12px;display:grid;place-items:center;background:color-mix(in srgb,var(--accent-2) 18%,transparent);color:var(--accent-2)}
.ftile .fi svg{width:24px;height:24px}
.ftile.q .fi{background:color-mix(in srgb,var(--accent) 15%,transparent);color:var(--accent)}
.ftile .fn{font-weight:700;font-size:16px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.ftile .fs{font-size:13.5px;color:var(--muted)}
.ftree{display:flex;flex-direction:column;gap:4px;max-height:40vh;overflow-y:auto}
.frow{border:0;background:none;display:flex;align-items:center;gap:10px;padding:10px 12px;border-radius:12px;text-align:left;font-size:16px;font-weight:600}
.frow:hover{background:var(--panel-2)}
.frow .fi{color:var(--accent-2);display:grid}.frow .fi svg{width:22px;height:22px}
.frow .fn{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.frow .ck{width:24px;height:24px;border-radius:7px;border:2px solid var(--line);display:grid;place-items:center;font-size:15px;color:#fff;flex:none}
.frow.on .ck{background:var(--grad);border-color:transparent}
/* creators */
.ccard{flex:none;width:156px;background:var(--panel);border:1px solid var(--line-2);border-radius:18px;padding:16px 12px;display:flex;flex-direction:column;align-items:center;gap:6px;text-align:center;cursor:pointer;box-shadow:var(--shadow-sm)}
.ccard b{font-size:15.5px;max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.ccard span{font-size:13px;color:var(--muted)}
.ccard .btn{margin-top:6px;padding:7px 14px;font-size:14px;min-width:0;width:100%}
.stats .lnk{cursor:pointer}
.stats .lnk:hover b{text-decoration:underline}
.prow{display:flex;align-items:center;gap:12px;padding:6px 0}
.prow .pt{flex:1;min-width:0;cursor:pointer}
.prow .pt b{display:block;font-size:16px}
.prow .pt span{color:var(--muted);font-size:14px}
.prow .btn{padding:7px 14px;font-size:14px;min-width:0}
.rate{display:inline-block;font-size:11.5px;font-weight:800;padding:1px 6px;border-radius:5px;margin-right:6px;background:var(--panel-2);color:var(--fg);vertical-align:1px}
.rate.r18{background:var(--danger);color:#fff}
.rate.r15{background:var(--accent-2);color:#2a1a00}
/* chats */
.clist{display:flex;flex-direction:column;gap:10px}
.crow{display:flex;align-items:center;gap:12px;background:var(--panel);border:1px solid var(--line-2);border-radius:16px;padding:12px;flex-wrap:wrap}
.crow .ct2{flex:1;min-width:140px}
.crow .ct2 b{display:block;font-size:16.5px}
.crow .ct2 span{font-size:14px;color:var(--muted)}
.crow .ct2 span.ok{color:var(--key)}
.cacts{display:flex;gap:8px;flex-wrap:wrap;align-items:center}
.cacts .btn{padding:8px 12px;font-size:14px;text-decoration:none}
#chat{display:flex;flex-direction:column}
.chat-top{display:flex;align-items:center;gap:12px;padding:12px max(16px,env(safe-area-inset-left,0px));border-bottom:1px solid var(--line-2);background:var(--panel);flex-wrap:wrap}
.chat-top b{display:block;font-size:16.5px}
.chat-top span{color:var(--muted);font-size:13.5px}
.msgs{flex:1;overflow-y:auto;padding:16px;display:flex;flex-direction:column;gap:8px}
.msg{max-width:78%;align-self:flex-start;background:var(--panel-2);padding:10px 14px;border-radius:18px 18px 18px 6px;font-size:16px;line-height:1.4;word-break:break-word;white-space:pre-wrap}
.msg.me{align-self:flex-end;background:var(--grad);color:#fff;border-radius:18px 18px 6px 18px}
.msg small{display:block;font-size:11.5px;opacity:.7;margin-top:3px}
.chat-in{padding:10px max(16px,env(safe-area-inset-left,0px));border-top:1px solid var(--line-2);background:var(--panel)}
/* signup birthday */
.bday{display:grid;grid-template-columns:1.4fr .9fr 1.1fr;gap:8px}
.bday select{font-size:16px;padding:11px 8px;border-radius:12px;background:var(--panel)}
.agepill{display:inline-flex;align-items:center;gap:6px;font-size:14px;font-weight:600;color:var(--muted)}

/* Terms of Service (in-app full-screen page) */
.tos{position:fixed;inset:0;z-index:70;background:var(--bg);display:flex;flex-direction:column;animation:fadeIn .2s ease}
.tos-bar{flex:none;display:flex;align-items:center;justify-content:space-between;gap:12px;padding:10px max(16px,env(safe-area-inset-left,0px));border-bottom:1px solid var(--line-2);background:var(--glass);backdrop-filter:blur(16px);-webkit-backdrop-filter:blur(16px)}
.tos-bar b{font-family:var(--f-display);font-size:20px;font-weight:800}
.tos-scroll{flex:1;overflow-y:auto;scroll-behavior:smooth}
.tos-wrap{max-width:1120px;margin:0 auto;padding-block:24px 80px;padding-left:max(16px,env(safe-area-inset-left,0px));padding-right:max(16px,env(safe-area-inset-right,0px));display:grid;gap:32px;font-size:17px;line-height:1.65}
@media (min-width:960px){.tos-wrap{grid-template-columns:250px minmax(0,1fr)}}
.tos .hero{grid-column:1/-1;padding:26px;border-radius:22px;background:var(--panel);border:1px solid var(--line);position:relative;overflow:hidden}
.tos .hero::before{content:"";position:absolute;inset:0 0 auto;height:6px;background:var(--grad)}
.tos .hero h1{margin:0 0 8px;font-family:var(--f-display);font-size:clamp(30px,6vw,44px);line-height:1.05;letter-spacing:-.03em}
.tos .hero p{margin:0;color:var(--muted);max-width:62ch}
.tos .meta{display:flex;flex-wrap:wrap;gap:10px;margin-top:16px}
.tos .meta span{font-size:14px;font-weight:600;padding:6px 12px;border-radius:999px;background:var(--panel-2)}
.tos nav.toc{align-self:start}
@media (min-width:960px){.tos nav.toc{position:sticky;top:0}}
.tos nav.toc h2{font-size:13px;letter-spacing:.1em;text-transform:uppercase;color:var(--muted);margin:0 0 10px}
.tos nav.toc ol{list-style:none;margin:0;padding:0;display:grid;gap:2px}
@media (max-width:959px){.tos nav.toc ol{grid-template-columns:repeat(auto-fill,minmax(210px,1fr))}}
.tos nav.toc a{display:block;padding:6px 10px;border-radius:9px;color:var(--muted);text-decoration:none;font-size:14.5px;line-height:1.35}
.tos nav.toc a:hover{background:var(--panel-2);color:var(--fg)}
.tos-main{min-width:0;max-width:72ch}
.tos section{margin-bottom:34px;scroll-margin-top:12px}
.tos h2.s{font-family:var(--f-display);font-size:26px;letter-spacing:-.02em;margin:0 0 10px;display:flex;gap:12px;align-items:baseline}
.tos h2.s b{font-size:15px;font-weight:800;color:#fff;background:var(--grad);border-radius:8px;padding:2px 8px;flex:none;font-family:var(--f-body)}
.tos h3{font-size:18px;margin:20px 0 6px}
.tos ul,.tos ol.l{padding-left:22px}
.tos li{margin:6px 0}
.tos .call{border-radius:16px;padding:16px 18px;background:color-mix(in srgb,var(--accent) 12%,var(--panel));border:1px solid color-mix(in srgb,var(--accent) 40%,transparent);margin:16px 0}
.tos .call strong{display:block;margin-bottom:4px}
.tos .tbl{overflow-x:auto;border:1px solid var(--line);border-radius:14px;margin:14px 0}
.tos table{width:100%;border-collapse:collapse;font-size:15.5px}
.tos th,.tos td{text-align:left;padding:11px 14px;border-bottom:1px solid var(--line);vertical-align:top}
.tos th{background:var(--panel-2);font-weight:700}
.tos tr:last-child td{border-bottom:0}
.tos .ph{background:color-mix(in srgb,var(--accent-2) 25%,transparent);border-radius:5px;padding:0 5px;font-weight:600}
.tos .caps{text-transform:uppercase;font-size:15px}
.tos footer{color:var(--muted);font-size:14.5px;border-top:1px solid var(--line);padding-top:20px}
/* export choices */
.exp-card{max-width:580px}
.choice{display:grid;gap:10px}
@media (min-width:560px){.choice{grid-template-columns:1fr 1fr}}
.opt{display:flex;flex-direction:column;align-items:flex-start;gap:10px;text-align:left;border:1px solid var(--line);background:var(--panel-2);border-radius:18px;padding:16px;transition:transform .15s,border-color .15s}
.opt:hover{border-color:var(--accent);transform:translateY(-2px)}
.opt .oi{width:50px;height:50px;border-radius:15px;display:grid;place-items:center;background:var(--panel);color:var(--accent);border:1px solid var(--line)}
.opt .oi svg{width:26px;height:26px}
.opt.pub .oi{background:var(--grad);color:#fff;border-color:transparent}
.opt .ot b{display:block;font-size:17.5px}
.opt .ot span{display:block;font-size:14.5px;color:var(--muted);line-height:1.45;margin-top:3px}
.opt .go{margin-top:auto;font-weight:700;font-size:15px;padding:8px 16px;border-radius:11px;background:var(--panel);border:1px solid var(--line)}
.opt.pub .go{background:var(--grad);color:#fff;border-color:transparent}
.opt.done .go{color:var(--key);border-color:var(--key)}
/* screen fitting: tiny phones, short screens and landscape phones */
:root[data-size="tiny"] body{font-size:15px}
:root[data-size="tiny"] .tool{min-width:64px}
:root[data-size="tiny"] .htitle{font-size:20px}
:root[data-compact="1"] #edit{grid-template-rows:minmax(96px,1fr) auto auto minmax(132px,32%)}
:root[data-compact="1"] .preview{padding:8px}
:root[data-compact="1"] .transport{padding-block:5px;gap:8px}
:root[data-compact="1"] .play{width:38px;height:38px}
:root[data-compact="1"] .icon-btn{width:34px;height:34px}
:root[data-compact="1"] .tool{padding:4px 6px;gap:3px;font-size:12px;min-width:64px}
:root[data-compact="1"] .tool .ti{width:32px;height:32px}
:root[data-compact="1"] .tool svg{width:19px;height:19px}
:root[data-compact="1"] .row.v .lane{height:46px}
:root[data-compact="1"] .row.a .lane{height:38px}
:root[data-compact="1"] header{min-height:50px;padding-block:5px}
:root[data-size="tiny"] .tc{font-size:12px;white-space:nowrap}
:root[data-size="tiny"] .transport select{max-width:112px;font-size:13px;padding:6px}
:root[data-size="tiny"] .transport{padding-inline:10px}
:root[data-size="tiny"] .tl-foot #tlInfo{display:none}
:root[data-short="1"] header{min-height:46px;padding-block:4px}
:root[data-short="1"] .htitle{font-size:19px}
:root[data-short="1"] .mode{transform:scale(.85)}
:root[data-short="1"] #nav{padding-block:2px}
:root[data-short="1"] .nb{padding-block:3px;font-size:11px}
:root[data-short="1"] .nb svg{width:21px;height:21px}
:root[data-short="1"] .nb.create .plus{height:30px;width:46px}
:root[data-short="1"] .transport{padding-block:4px}
:root[data-short="1"] .play{width:38px;height:38px}
:root[data-short="1"] .tool{padding:3px 6px;font-size:11.5px;gap:3px}
:root[data-short="1"] .tool .ti{width:32px;height:32px}
:root[data-short="1"] .row.v .lane{height:44px}
:root[data-short="1"] .row.a .lane{height:36px}
:root[data-short="1"][data-orient="land"] #edit{grid-template-columns:minmax(0,1fr) minmax(0,1.15fr);grid-template-rows:minmax(0,1fr) auto auto;grid-template-areas:"preview tl" "transport tl" "tools tools"}
:root[data-short="1"][data-orient="land"] .tl{border-left:1px solid var(--line-2)}
:root[data-short="1"][data-orient="land"] .insp{max-height:80%}
:root[data-short="1"] .meta{padding-bottom:10px}
:root[data-short="1"] .side{gap:8px;bottom:10px}
:root[data-short="1"] .side button i{width:40px;height:40px}
.check{display:flex;gap:12px;align-items:flex-start;padding:12px;border-radius:14px;background:var(--panel);border:1px solid var(--line)}
.check .ci{width:38px;height:38px;border-radius:11px;display:grid;place-items:center;background:color-mix(in srgb,var(--key) 18%,transparent);color:var(--key);flex:none}
.check .ci svg{width:22px;height:22px}
.check b{display:block;font-size:15.5px}
.check span:not(.ci){display:block;font-size:14px;color:var(--muted);line-height:1.45;margin-top:2px}
.check.r15 .ci{background:color-mix(in srgb,var(--accent-2) 22%,transparent);color:var(--accent-2)}
.check.r18 .ci,.check.bad .ci{background:color-mix(in srgb,var(--danger) 20%,transparent);color:var(--danger)}
.sync{display:flex;gap:10px;align-items:flex-start;padding:12px;border-radius:14px;background:var(--panel-2);font-size:14.5px;line-height:1.45}
.sync b{display:block;font-size:15.5px}
.sync span{color:var(--muted)}
</style>


<div id="app">
  <header>
    <button class="hback" id="hBack" hidden aria-label="Back"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M15 5l-7 7 7 7"/></svg></button>
    <div class="htitle" id="hTitle"></div>
    <span class="hsp"></span>
    <button class="mode" id="modeBtn" role="switch" aria-label="Dark mode" aria-checked="true"><span class="dot l"></span><span class="dot r"></span><span class="knob"><svg class="moon" viewBox="0 0 24 24" fill="currentColor"><path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5z"/></svg><svg class="sun" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><circle cx="12" cy="12" r="4" fill="currentColor"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg></span></button>
    <button class="mechip" id="meChip" hidden aria-label="Your account"></button>
  </header>
  <main>
    <section class="view" id="splash"><div class="center-state"><div class="spinner"></div><p>Loading Reelcut…</p></div></section>
    <section class="view" id="auth" hidden></section>
    <section class="view page" id="home" hidden></section>
    <section class="view" id="edit" hidden>
      <div class="preview" id="previewBox">
        <canvas id="cv" width="540" height="960"></canvas>
        <div class="pickhint" id="pickHint" hidden>Tap the color to remove</div>
        <div class="start" id="startEmpty">
          <div class="ico"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><rect x="3" y="5" width="13" height="14" rx="2"/><path d="m16 10 5-3v10l-5-3"/><path d="M9.5 9v6M6.5 12h6"/></svg></div>
          <h2>Start something new</h2>
          <p>Add videos, photos or music. Then cut, add text and filters, mix the sound and use green screen.</p>
          <button class="btn primary" id="startAdd">Add video or photo</button>
        </div>
      </div>
      <div class="transport">
        <button class="play" id="playBtn" aria-label="Play"></button>
        <span class="tc"><b id="tcNow">00:00:00</b> / <span id="tcDur">00:00:00</span></span>
        <span class="sp"></span>
        <button class="icon-btn" id="undoBtn" aria-label="Undo" title="Undo"><svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M9 14 4 9l5-5"/><path d="M4 9h10a6 6 0 0 1 0 12h-3"/></svg></button>
        <select id="aspect" aria-label="Frame size">
          <option value="9:16">9:16 Vertical</option>
          <option value="1:1">1:1 Square</option>
          <option value="16:9">16:9 Wide</option>
        </select>
      </div>
      <div class="tools" id="tools"></div>
      <div class="tl">
        <div class="tl-scroll" id="tlScroll"><div class="tl-inner" id="tlInner"></div></div>
        <div class="tl-foot">
          <span id="tlInfo">Drag clips to move · drag edges to trim</span>
          <span class="sp"></span>
          <button class="mini" id="zoomOut" aria-label="Zoom out">−</button>
          <button class="mini" id="zoomIn" aria-label="Zoom in">+</button>
        </div>
      </div>
      <aside class="insp" id="insp"></aside>
    </section>
    <section class="view" id="scrolls" hidden>
      <div class="feed" id="feed"></div>
    </section>
    <section class="view page" id="mine" hidden></section>
    <section class="view page" id="watch" hidden></section>
    <section class="view page" id="profile" hidden></section>
    <section class="view page" id="chats" hidden></section>
    <section class="view" id="chat" hidden></section>
    <section class="view page" id="library" hidden></section>
  </main>
  <nav id="nav" hidden>
    <button class="nb" data-go="home"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round"><path d="M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6h-6v6H4a1 1 0 0 1-1-1z"/></svg><span>Home</span></button>
    <button class="nb" data-go="scrolls"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round"><rect x="6" y="2.5" width="12" height="19" rx="2.5"/><path d="m10.5 9.5 4 2.5-4 2.5z" fill="currentColor"/></svg><span>Scrolls</span></button>
    <div class="nbwrap" id="createWrap"><button class="nb create" data-go="edit"><span class="plus"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg></span><span>Create</span></button><button class="btn primary navexp" id="exportBtn" hidden><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3v12M7 8l5-5 5 5M5 15v4a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-4"/></svg>Export</button></div>
    <button class="nb" data-go="chats"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round"><path d="M21 12a8.5 8.5 0 0 1-12.4 7.6L3 21l1.5-5.2A8.5 8.5 0 1 1 21 12z"/></svg><span>Chats</span></button>
    <button class="nb" data-go="library"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round"><path d="M3 6.5A2.5 2.5 0 0 1 5.5 4h4l2 2.5h7A2.5 2.5 0 0 1 21 9v8.5a2.5 2.5 0 0 1-2.5 2.5h-13A2.5 2.5 0 0 1 3 17.5z"/></svg><span>Library</span></button>
  </nav>
</div>
<div id="tosView" class="tos" hidden role="dialog" aria-modal="true" aria-label="Terms of Service">
  <div class="tos-bar"><b>Terms of Service</b><button class="btn" id="tosClose">Close</button></div>
  <div class="tos-scroll" id="tosScroll"><div class="tos-wrap">
    <div class="hero">
    <h1>Terms of Service</h1>
    <p>These are the rules for using Reelcut, the app where you edit videos and share Videos and Scrolls. Please read them. By creating an account or using Reelcut, you agree to them.</p>
    <div class="meta"><span>Effective November 28, 2026</span><span>Version 1.0</span><span>About a 15-minute read</span></div>
  </div>

  
    <nav class="toc" aria-label="Contents">
    <h2>Contents</h2>
    <ol>
      <li><a href="#s1">1. Who we are</a></li>
      <li><a href="#s2">2. Agreeing to these Terms</a></li>
      <li><a href="#s3">3. Age requirements</a></li>
      <li><a href="#s4">4. Kids under 13 &amp; parental consent</a></li>
      <li><a href="#s5">5. Your account</a></li>
      <li><a href="#s6">6. Content ratings</a></li>
      <li><a href="#s7">7. Community rules</a></li>
      <li><a href="#s8">8. Your content and our license</a></li>
      <li><a href="#s9">9. Music, green screen &amp; other people's stuff</a></li>
      <li><a href="#s10">10. Chats, calls &amp; contacts</a></li>
      <li><a href="#s11">11. Following, likes, comments &amp; views</a></li>
      <li><a href="#s12">12. Folders &amp; your library</a></li>
      <li><a href="#s13">13. Emails</a></li>
      <li><a href="#s14">14. Privacy</a></li>
      <li><a href="#s15">15. Reporting &amp; moderation</a></li>
      <li><a href="#s16">16. Copyright complaints</a></li>
      <li><a href="#s17">17. Storage, uploads &amp; limits</a></li>
      <li><a href="#s18">18. Devices &amp; availability</a></li>
      <li><a href="#s19">19. Safety &amp; dangerous stunts</a></li>
      <li><a href="#s20">20. Ending your account</a></li>
      <li><a href="#s21">21. Disclaimers</a></li>
      <li><a href="#s22">22. Limits on liability</a></li>
      <li><a href="#s23">23. Disputes</a></li>
      <li><a href="#s24">24. Changes to these Terms</a></li>
      <li><a href="#s25">25. The odds and ends</a></li>
      <li><a href="#s26">26. Contact us</a></li>
    </ol>
  </nav>
    <div class="tos-main">
    <div class="call"><strong>Draft. Have a lawyer review this before you launch.</strong>These Terms are a starting template, not legal advice. Fill in the highlighted placeholders and check the rules for every country and state where Reelcut is available, especially laws about children's privacy such as COPPA in the U.S. and GDPR-K in Europe.</div>

    <section id="s1"><h2 class="s"><b>1</b>Who we are</h2>
      <p>Reelcut ("Reelcut," "we," "us" or "our") is run by <span class="ph">[Company or owner name]</span>, located at <span class="ph">[mailing address]</span>. "You" means the person using Reelcut. If you're under 13, "you" also includes the parent or guardian who gave consent for you.</p>
      <p>"Reelcut" covers the app, the website, the video editor, the Home feed, Scrolls, Videos, Chats, Library and anything else we offer under the Reelcut name.</p>
    </section>

    <section id="s2"><h2 class="s"><b>2</b>Agreeing to these Terms</h2>
      <p>When you tap <strong>Create account</strong> or use Reelcut in any way, you agree to these Terms and to our Privacy Policy. If you don't agree, please don't use Reelcut.</p>
      <p>If you use Reelcut for a school, club or business, you promise you're allowed to agree to these Terms for that group.</p>
    </section>

    <section id="s3"><h2 class="s"><b>3</b>Age requirements</h2>
      <p>You have to tell us your real birthday (month, day and year) when you sign up. We use it to decide what you can watch, what you can post, and whether you can chat. Lying about your age breaks these Terms and can get your account closed.</p>
      <div class="tbl"><table>
        <thead><tr><th>Your age</th><th>What you can watch</th><th>What you can post</th><th>Chats &amp; calls</th></tr></thead>
        <tbody>
          <tr><td>Under 13</td><td>All-ages only</td><td>All-ages only</td><td>Not allowed</td></tr>
          <tr><td>13–14</td><td>All-ages only</td><td>All-ages only</td><td>Trusted contacts only</td></tr>
          <tr><td>15–17</td><td>All-ages and 15+</td><td>All-ages and 15+</td><td>Trusted contacts only</td></tr>
          <tr><td>18 and up</td><td>Everything, including 18+</td><td>Everything allowed by these Terms</td><td>Trusted contacts only</td></tr>
        </tbody>
      </table></div>
      <p>If the law where you live sets a higher minimum age for apps like Reelcut, that higher age applies to you.</p>
    </section>

    <section id="s4"><h2 class="s"><b>4</b>Kids under 13 &amp; parental consent</h2>
      <div class="call"><strong>Kids under 13 need a parent or guardian's consent to use Reelcut.</strong>If you are under 13, you may not create an account or use Reelcut unless your parent or legal guardian has read these Terms and the Privacy Policy and agreed to them for you.</div>
      <ul>
        <li>During sign-up, a child under 13 must enter a parent or guardian's name and email, and the parent must confirm they agree.</li>
        <li>The parent or guardian is responsible for the child's account and everything that happens on it.</li>
        <li>Accounts for kids under 13 can only watch and post <strong>All ages</strong> content. They can't use Chats or calls, and we don't ask them for a phone number or iMessage email.</li>
        <li>Parents can ask us at any time to see, change or delete the information in their child's account, or to stop collecting it. Email <span class="ph">[privacy email]</span> from the parent email on file.</li>
        <li>If we learn that a child under 13 is using Reelcut without parental consent, we will close the account and delete its information.</li>
        <li>We may ask for extra proof that you're the parent or guardian before we make changes.</li>
      </ul>
    </section>

    <section id="s5"><h2 class="s"><b>5</b>Your account</h2>
      <ul>
        <li>One person, one account. Don't share your account or let other people use it.</li>
        <li>Pick a username that isn't rude, doesn't pretend to be someone else, and doesn't include your phone number, address or school.</li>
        <li>Keep your password secret. Use at least 8 characters, and don't reuse a password from another app.</li>
        <li>You're responsible for everything done with your account. Tell us right away if you think someone else got into it.</li>
        <li>Keep your email, birthday and phone or iMessage email accurate. Your birthday can only be changed by contacting us.</li>
        <li>We may take back a username if it's being squatted, impersonates someone, or infringes a trademark.</li>
        <li>Accounts can't be bought, sold, traded or transferred.</li>
      </ul>
    </section>

    <section id="s6"><h2 class="s"><b>6</b>Content ratings</h2>
      <p>Every Video and Scroll gets a rating. When you publish, you must pick the honest one.</p>
      <div class="tbl"><table>
        <thead><tr><th>Rating</th><th>What it means</th></tr></thead>
        <tbody>
          <tr><td><strong>All ages</strong></td><td>No swearing, no scary or gross content, nothing romantic beyond a hug. Fine for a 6-year-old.</td></tr>
          <tr><td><strong>15+</strong></td><td>Some milder swearing, mild crude humor, or cartoon-style action. No strong swear words.</td></tr>
          <tr><td><strong>18+</strong></td><td>Strong language, mature themes or intense scenes that are still allowed under section 7. Never anything sexual, hateful or illegal.</td></tr>
        </tbody>
      </table></div>
      <ul>
        <li>Reelcut checks titles and on-screen text for swear words and won't let you choose a rating lower than what it finds. It <strong>can't</strong> hear what's said in your video, so rating spoken words correctly is your job.</li>
        <li>If viewers report a video, we may raise its rating or remove it, even if you rated it lower.</li>
        <li>Rating something lower than it should be, on purpose, so kids see it, is a serious violation and can get your account closed right away.</li>
        <li>Comments and chats with swear words are partly hidden with asterisks for younger viewers.</li>
      </ul>
    </section>

    <section id="s7"><h2 class="s"><b>7</b>Community rules</h2>
      <p>These rules apply to everything: Videos, Scrolls, titles, text overlays, comments, profile names, bios, folder names and chats.</p>
      <h3>Never allowed, for any age</h3>
      <ul>
        <li>Nudity, sexual content, or anything that sexualizes a minor in any way. We report child sexual abuse material to the authorities.</li>
        <li>Bullying, harassment, threats, doxxing (sharing someone's address, school, phone number or other private info) or encouraging self-harm.</li>
        <li>Hate speech or slurs about race, ethnicity, religion, disability, gender, sexual orientation or any other protected trait.</li>
        <li>Real violence, gore, animal cruelty, or showing weapons in a threatening way.</li>
        <li>Selling or promoting drugs, vapes, alcohol, weapons or gambling to anyone, and especially to minors.</li>
        <li>Scams, phishing, "send me your password" tricks, fake giveaways, pyramid schemes and get-rich-quick posts.</li>
        <li>Pretending to be another person, a brand or a Reelcut employee.</li>
        <li>Spam: posting the same thing over and over, follow-for-follow chains, fake likes or fake views.</li>
        <li>Recording people who didn't agree to it, especially in bathrooms, locker rooms, classrooms or their homes.</li>
        <li>Sharing someone else's private messages or chats without their permission.</li>
        <li>Anything illegal where you live or where we operate.</li>
      </ul>
      <h3>Also not cool</h3>
      <ul>
        <li>Pranks that humiliate someone, scare little kids, or could get someone hurt.</li>
        <li>Posting a video of a friend after they asked you to take it down.</li>
        <li>Clickbait titles that have nothing to do with the video.</li>
        <li>Misleading medical or safety advice presented as fact.</li>
        <li>Using bots, scripts or scrapers to post, like, follow, comment or download in bulk.</li>
        <li>Trying to break, hack, overload or reverse-engineer Reelcut, or get around age ratings or other limits.</li>
        <li>Making new accounts to get around a ban.</li>
      </ul>
    </section>

    <section id="s8"><h2 class="s"><b>8</b>Your content and our license</h2>
      <p><strong>You own what you make.</strong> Your Videos, Scrolls, titles, comments and other content stay yours.</p>
      <p>When you publish on Reelcut, you give us a worldwide, non-exclusive, royalty-free license to host, store, copy, show, play, format (for example, split long videos into parts), and share your content inside Reelcut. We need this to run the app. This license lasts until you delete the content, except where:</p>
      <ul>
        <li>someone else already saved it to a folder, shared a link, or replied in comments,</li>
        <li>we need to keep a copy for legal reasons or to investigate a rule break, or</li>
        <li>copies remain for a short time in backups.</li>
      </ul>
      <p>You promise you have all the rights needed to post your content, and that it follows these Terms. Videos you only export and save to your device, without publishing, aren't shared with anyone.</p>
      <p>The Reelcut name, logo, app design, editor features, filters, text styles and fonts provided in the app are ours or our licensors'. You can't copy them to make your own app.</p>
    </section>

    <section id="s9"><h2 class="s"><b>9</b>Music, green screen &amp; other people's stuff</h2>
      <ul>
        <li>Only use music, sound effects, clips, images and green-screen backgrounds you have the right to use. "I found it online" doesn't give you that right.</li>
        <li>Don't put other people's faces or voices in your videos, including by using green screen or editing, in a way that embarrasses them, misleads viewers, or that they didn't agree to.</li>
        <li>No deepfakes of real people that could fool someone into thinking they really said or did something.</li>
        <li>Logos and brand names may show up in your videos, but don't make it look like a brand sponsors you if it doesn't.</li>
        <li>If you're paid or given free stuff to post something, say so clearly in the title, for example "#ad" or "sponsored."</li>
      </ul>
    </section>

    <section id="s10"><h2 class="s"><b>10</b>Chats, calls &amp; contacts</h2>
      <ul>
        <li>Chats and calls are only for people <strong>13 and older</strong>.</li>
        <li>People 13 and older must give a phone number or iMessage email. It's used only to match you with people who already have you in their contacts.</li>
        <li>You can only chat with or call someone if <strong>you have them in your contacts and they have you in theirs</strong>. Strangers can't message you.</li>
        <li>If you choose "Find from my contacts," your device asks your permission first. Reelcut only uses the contacts you pick. Phone numbers and emails are scrambled (hashed) before they're used to find matches.</li>
        <li>Chats are end-to-end encrypted. That means we can't read them, so we can't recover lost messages either.</li>
        <li>Calls open your device's own Phone or FaceTime app. Your carrier's or Apple's terms and charges apply to those calls, not ours.</li>
        <li>The community rules in section 7 apply in chats too. If someone makes you feel unsafe, remove them from your contacts, tell a trusted adult, and report it to us.</li>
      </ul>
    </section>

    <section id="s11"><h2 class="s"><b>11</b>Following, likes, comments &amp; views</h2>
      <ul>
        <li>Anyone with an account can see who you follow, who follows you, your public posts, and your like counts.</li>
        <li>View counts count each person once per video. They're estimates, not a promise.</li>
        <li>The For you feed is picked by a computer based on what you watch, like and follow. It isn't perfect, and it isn't a recommendation from us that something is true, safe or good.</li>
        <li>Video creators can delete comments on their own videos.</li>
        <li>Buying, selling or trading followers, likes, comments or views isn't allowed.</li>
      </ul>
    </section>

    <section id="s12"><h2 class="s"><b>12</b>Folders &amp; your library</h2>
      <ul>
        <li>Folders, including folders inside folders, are private to you.</li>
        <li>Saving someone's video in a folder doesn't give you a copy. If they delete it or it becomes hidden for your age, it disappears from your folder.</li>
        <li>Folder names follow the community rules too.</li>
        <li>Deleting a folder deletes every folder inside it. This can't be undone.</li>
      </ul>
    </section>

    <section id="s13"><h2 class="s"><b>13</b>Emails</h2>
      <ul>
        <li>When you sign up, you choose whether you want emails about new videos and updates. You can change that any time in your account menu.</li>
        <li>Even if you say no, we may still send important emails about your account, your safety, or changes to these Terms.</li>
        <li>We never sell your email address.</li>
        <li>We never ask for your password by email. If someone does, it isn't us.</li>
      </ul>
    </section>

    <section id="s14"><h2 class="s"><b>14</b>Privacy</h2>
      <p>Our Privacy Policy, at <span class="ph">[privacy policy link]</span>, explains what we collect and why. In short:</p>
      <ul>
        <li><strong>Public:</strong> your display name, username, profile color, bio, published videos, follows and comments.</li>
        <li><strong>Private:</strong> your email, birthday, phone or iMessage email, password (stored only in scrambled form), contacts list, folders and chats. Only you, or your parent if you're under 13, can see them.</li>
        <li>Your birthday is used to apply age ratings and is never shown to other people.</li>
        <li>On some devices, Reelcut can run in "on this device" mode. Your account and videos are then saved only in that browser. If you clear your browser data, they're gone.</li>
      </ul>
    </section>

    <section id="s15"><h2 class="s"><b>15</b>Reporting &amp; moderation</h2>
      <ul>
        <li>Tap <strong>Report</strong> on any video you think has swearing or is inappropriate. Reports are anonymous to the creator.</li>
        <li>When enough people report a video, Reelcut hides it from younger viewers automatically while it's reviewed.</li>
        <li>We may remove content, lower its reach, change its rating, or limit, suspend or close accounts that break these Terms. Usually we'll tell you why, unless that would put someone at risk or break the law.</li>
        <li>Filing false reports to get back at someone is itself a rule break.</li>
        <li>If you think we got it wrong, email <span class="ph">[appeals email]</span> within 30 days and we'll take another look.</li>
        <li>If someone is in immediate danger, call your local emergency number (911 in the U.S.) first.</li>
      </ul>
    </section>

    <section id="s16"><h2 class="s"><b>16</b>Copyright complaints</h2>
      <p>If you believe something on Reelcut infringes your copyright, send a notice to our copyright agent at <span class="ph">[copyright email / address]</span>. Include:</p>
      <ol class="l">
        <li>your contact information,</li>
        <li>a description of the work you say is copied,</li>
        <li>a link to the video or Scroll,</li>
        <li>a statement that you believe in good faith the use isn't authorized,</li>
        <li>a statement, under penalty of perjury, that your notice is accurate and you're the owner or authorized to act for them, and</li>
        <li>your physical or electronic signature.</li>
      </ol>
      <p>We may remove the content and let the uploader know. Uploaders can send a counter-notice. Accounts that repeatedly infringe will be closed.</p>
    </section>

    <section id="s17"><h2 class="s"><b>17</b>Storage, uploads &amp; limits</h2>
      <ul>
        <li>Exports are recorded in real time, so a 10-minute video takes about 10 minutes. Keep the app open while it exports.</li>
        <li>Long videos are uploaded in parts and play back as one. Each part has a size limit, and Reelcut has a total storage limit.</li>
        <li>We may set or change limits on video length, file size, number of posts, folders, comments or messages to keep Reelcut working for everyone.</li>
        <li>Projects in the editor aren't saved if you close the app before exporting. Keep your own backups of anything important.</li>
        <li>We aren't a backup service. Content can be lost, and we aren't responsible for keeping copies of it.</li>
      </ul>
    </section>

    <section id="s18"><h2 class="s"><b>18</b>Devices &amp; availability</h2>
      <ul>
        <li>Reelcut runs in modern web browsers on iPhone, iPad, Android, Windows, Mac and Chromebook, and you can add it to your home screen. Some features, such as picking from your contacts or full-screen video, depend on what your device allows.</li>
        <li>You need an internet connection for most features. Your mobile data charges apply.</li>
        <li>We may update, change, pause or stop features at any time, including for maintenance. We'll try to give notice when we can.</li>
        <li>If you use Reelcut through an app store, that store's rules also apply. Apple and Google aren't responsible for Reelcut.</li>
      </ul>
    </section>

    <section id="s19"><h2 class="s"><b>19</b>Safety &amp; dangerous stunts</h2>
      <ul>
        <li>Don't film while driving, biking, skating or crossing the street.</li>
        <li>No dangerous "challenges," including choking, fire, eating things that aren't food, jumping from heights, or stunts on roofs, trains or traffic.</li>
        <li>Don't trespass to get a shot. Respect "no filming" signs.</li>
        <li>Never post where you live, your school, your daily routine or your real-time location.</li>
        <li>Never agree to meet someone in person you only know from Reelcut. If you're under 18, talk to a trusted adult first about anyone who asks.</li>
        <li>Take breaks. You can stop scrolling any time, and that's a good thing.</li>
      </ul>
    </section>

    <section id="s20"><h2 class="s"><b>20</b>Ending your account</h2>
      <ul>
        <li>You can stop using Reelcut at any time. To delete your account and its information, email <span class="ph">[support email]</span> from the email on your account. Parents can do this for kids under 13.</li>
        <li>We may suspend or close your account if you break these Terms, if the law requires it, or if your account puts others at risk.</li>
        <li>We may delete accounts that have been inactive for more than <span class="ph">[24 months]</span>, after warning you by email.</li>
        <li>Sections that by their nature should keep applying after your account ends will keep applying. That includes 8, 16 and 21 through 25.</li>
      </ul>
    </section>

    <section id="s21"><h2 class="s"><b>21</b>Disclaimers</h2>
      <p class="caps">Reelcut is provided "as is" and "as available." To the fullest extent the law allows, we make no promises or warranties of any kind, express or implied, including that Reelcut will be uninterrupted, error-free, secure, or that content on it is accurate, appropriate or safe. Age ratings and filters reduce, but cannot fully prevent, exposure to content you may find inappropriate.</p>
      <p>Videos and comments are made by users, not by us. They don't reflect our views.</p>
    </section>

    <section id="s22"><h2 class="s"><b>22</b>Limits on liability</h2>
      <p class="caps">To the fullest extent the law allows, Reelcut and its owners, employees and partners won't be liable for any indirect, incidental, special, consequential or punitive damages, or for lost data, lost profits or lost content, arising from your use of Reelcut. Our total liability for any claim is limited to the greater of $50 or the amount you paid us in the 12 months before the claim.</p>
      <p>Some places don't allow these limits, so some of them may not apply to you.</p>
      <p>You agree to cover our costs, including reasonable legal fees, if someone makes a claim against us because of content you posted or because you broke these Terms.</p>
    </section>

    <section id="s23"><h2 class="s"><b>23</b>Disputes</h2>
      <ul>
        <li>Please contact us first at <span class="ph">[support email]</span>. Most problems can be fixed by talking.</li>
        <li>These Terms are governed by the laws of <span class="ph">[state / country]</span>, without regard to its conflict-of-law rules.</li>
        <li>Any lawsuit must be brought in the courts located in <span class="ph">[county, state]</span>, unless the law where you live gives you the right to sue locally.</li>
        <li>If you're a consumer in the EU, UK or another place with mandatory consumer protections, nothing in these Terms takes those rights away.</li>
      </ul>
    </section>

    <section id="s24"><h2 class="s"><b>24</b>Changes to these Terms</h2>
      <p>We may update these Terms as Reelcut grows. If a change is important, we'll let you know in the app or by email at least 14 days before it takes effect, unless the change is needed sooner for safety or legal reasons. If you keep using Reelcut after the change, you accept the new Terms. If you don't agree, you can delete your account.</p>
    </section>

    <section id="s25"><h2 class="s"><b>25</b>The odds and ends</h2>
      <ul>
        <li><strong>Whole agreement:</strong> these Terms, plus the Privacy Policy and any rules shown in the app, are the whole agreement between you and us about Reelcut.</li>
        <li><strong>If part doesn't hold up:</strong> if a court says one part of these Terms can't be enforced, the rest still applies.</li>
        <li><strong>No waiver:</strong> if we don't enforce a rule right away, we haven't given up the right to enforce it later.</li>
        <li><strong>Transfer:</strong> we may transfer these Terms if Reelcut is sold or merged. You can't transfer them without our OK.</li>
        <li><strong>Feedback:</strong> if you send us ideas or suggestions, we can use them without paying you or owing you anything.</li>
        <li><strong>Export rules:</strong> you can't use Reelcut if you're barred from doing so under U.S. or other applicable sanctions laws.</li>
        <li><strong>Language:</strong> if we translate these Terms, the English version controls where the law allows.</li>
        <li><strong>Headings:</strong> section titles and the friendly wording are there to help you read. They don't change the meaning of the rules.</li>
        <li><strong>Things outside our control:</strong> we aren't responsible for delays or failures caused by events beyond our reasonable control, such as power outages, internet failures, natural disasters or the rare rogue squirrel chewing through a cable.</li>
      </ul>
    </section>

    <section id="s26"><h2 class="s"><b>26</b>Contact us</h2>
      <ul>
        <li>General support: <span class="ph">[support email]</span></li>
        <li>Privacy and parent requests: <span class="ph">[privacy email]</span></li>
        <li>Copyright notices: <span class="ph">[copyright email]</span></li>
        <li>Mail: <span class="ph">[mailing address]</span></li>
      </ul>
    </section>

    <footer>© 2026 <span class="ph">[Company or owner name]</span>. Reelcut Terms of Service, version 1.0, effective November 28, 2026.</footer>
  </div>
  </div></div>
</div>
<div id="mediaPool" aria-hidden="true" style="position:fixed;left:0;top:0;width:2px;height:2px;overflow:hidden;opacity:0;pointer-events:none"></div>
<input type="file" id="fVideo" accept="video/*,image/*" multiple hidden>
<input type="file" id="fAudio" accept="audio/*,video/*" multiple hidden>
<input type="file" id="fBg" accept="video/*,image/*" hidden>
<div id="modal" class="modal" hidden></div>
<div id="toast" hidden></div>

<script>
(() => {
"use strict";
// A copy of this app exactly as it was loaded, so the setup screen can hand you a connected copy of the file.
const ORIGINAL_HTML = "<!doctype html>\n" + document.documentElement.outerHTML;
const $ = (s, r = document) => r.querySelector(s);
const FPS = 30;
const LBL_W = 48;
const MAX_UPLOAD = 20 * 1024 * 1024;
const ASPECTS = { "9:16": [540, 960], "1:1": [720, 720], "16:9": [960, 540] };

/* ---------------- icons ---------------- */
const I = (p) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${p}</svg>`;
const ICON = {
  play: '<svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor"><path d="M7 4.5v15l13-7.5z"/></svg>',
  pause: '<svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor"><rect x="6" y="4.5" width="4" height="15" rx="1"/><rect x="14" y="4.5" width="4" height="15" rx="1"/></svg>',
  addv: I('<rect x="3" y="5" width="13" height="14" rx="2"/><path d="m16 10 5-3v10l-5-3"/><path d="M9.5 9v6M6.5 12h6"/>'),
  adda: I('<path d="M9 18V6l11-2v12"/><circle cx="6" cy="18" r="3"/><circle cx="17" cy="16" r="3"/>'),
  split: I('<circle cx="6" cy="6" r="3"/><circle cx="6" cy="18" r="3"/><path d="M20 4 8.1 15.9M14.5 14.5 20 20M8.1 8.1 12 12"/>'),
  del: I('<path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/>'),
  dup: I('<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3"/>'),
  vol: I('<path d="M11 5 6 9H3v6h3l5 4z"/><path d="M15.5 8.5a5 5 0 0 1 0 7M18.5 5.5a9 9 0 0 1 0 13"/>'),
  key: I('<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M12 8a2.5 2.5 0 1 1 0 5 2.5 2.5 0 0 1 0-5zM7.5 20c.6-3 2.3-5 4.5-5s3.9 2 4.5 5"/>'),
  adj: I('<path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0"/><circle cx="16" cy="6" r="2"/><circle cx="10" cy="12" r="2"/><circle cx="18" cy="18" r="2"/>'),
  vtrack: I('<rect x="3" y="4" width="18" height="6" rx="1.5"/><rect x="3" y="14" width="10" height="6" rx="1.5"/><path d="M18 14v6M15 17h6"/>'),
  atrack: I('<path d="M3 12h2l2-5 3 10 3-8 2 3h2"/><path d="M19 9v6M16 12h6"/>'),
  newp: I('<path d="M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9z"/><path d="M14 3v6h6M12 12v6M9 15h6"/>'),
  film: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="5" width="18" height="14" rx="2"/><path d="M3 10h18"/></svg>',
  note: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M9 18V6l10-2v12"/><circle cx="6" cy="18" r="3"/></svg>',
  soundOn: I('<path d="M11 5 6 9H3v6h3l5 4z"/><path d="M15.5 8.5a5 5 0 0 1 0 7M18.5 5.5a9 9 0 0 1 0 13"/>'),
  soundOff: I('<path d="M11 5 6 9H3v6h3l5 4z"/><path d="m16 9 6 6M22 9l-6 6"/>'),
  plus: I('<path d="M12 5v14M5 12h14"/>'),
  text: I('<path d="M5 6V4h14v2M12 4v16M9 20h6"/>'),
  fx: I('<circle cx="9" cy="9" r="5"/><circle cx="15" cy="9" r="5"/><circle cx="12" cy="15" r="5"/>'),
};

/* ---------------- state ---------------- */
const S = {
  aspect: "9:16", W: 540, H: 960,
  media: {}, tracks: [], clips: [],
  t: 0, playing: false, sel: null, zoom: 56,
  exporting: false,
};
let uid = 1; const nid = (p) => p + (uid++).toString(36) + Math.random().toString(36).slice(2, 6);
const history = [];

const cv = $("#cv"); const ctx = cv.getContext("2d", { willReadFrequently: true });
const kc = document.createElement("canvas"); const kctx = kc.getContext("2d", { willReadFrequently: true });
const els = new Map(); // key -> media element
let dirty = true;

/* ---------------- helpers ---------------- */
function fmt(t) {
  t = Math.max(0, t || 0);
  const m = Math.floor(t / 60), s = Math.floor(t % 60), f = Math.floor((t % 1) * FPS);
  return `${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}:${String(f).padStart(2, "0")}`;
}
function fmtShort(t) { return t >= 60 ? `${Math.floor(t / 60)}m${String(Math.round(t % 60)).padStart(2, "0")}s` : `${t.toFixed(1)}s`; }
let toastT;
// Put the cursor in a box a moment after a screen opens, but never steal it if you've already started typing somewhere.
function focusSoon(el, ms = 50, select) {
  setTimeout(() => {
    const t = typeof el === "function" ? el() : el; if (!t || !t.isConnected) return;
    const a = document.activeElement;
    if (a && a !== t && a !== document.body && /^(INPUT|TEXTAREA|SELECT)$/.test(a.tagName)) return;
    t.focus(); if (select && t.select) t.select();
  }, ms);
}
function toast(msg, ms = 2600) { const el = $("#toast"); el.textContent = msg; el.hidden = false; clearTimeout(toastT); toastT = setTimeout(() => el.hidden = true, ms); }
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const trackOf = (id) => S.tracks.find(t => t.id === id);
const kindOfClip = (c) => S.media[c.mediaId]?.type === "audio" ? "audio" : "video";
const clipById = (id) => S.clips.find(c => c.id === id);
function projectDur() { return S.clips.reduce((m, c) => Math.max(m, c.start + c.dur), 0); }
function srcDur(m) { return (m.type === "video" || m.type === "audio") ? (m.duration || 0) : Infinity; }
function snapshot() { return JSON.stringify({ tracks: S.tracks, clips: S.clips }); }
function pushHistory() { history.push(snapshot()); if (history.length > 60) history.shift(); $("#undoBtn").disabled = false; }
function undo() {
  const s = history.pop(); if (!s) return;
  const o = JSON.parse(s); S.tracks = o.tracks; S.clips = o.clips;
  if (S.sel && !clipById(S.sel)) S.sel = null;
  cleanupEls(); renderAll(); $("#undoBtn").disabled = !history.length;
}

/* ---------------- text overlays, filters, fades ---------------- */
const FILTERS = {
  none: "none", vivid: "saturate(1.55) contrast(1.08)", warm: "sepia(.25) saturate(1.35) hue-rotate(-8deg)", cool: "saturate(1.1) hue-rotate(14deg) brightness(1.04)",
  bw: "grayscale(1) contrast(1.18)", vintage: "sepia(.55) contrast(.9) brightness(1.06) saturate(.85)", faded: "contrast(.82) brightness(1.12) saturate(.7)", drama: "contrast(1.45) saturate(1.2) brightness(.9)",
};
const FILTER_NAMES = [["none", "Original"], ["vivid", "Vivid"], ["warm", "Warm"], ["cool", "Cool"], ["bw", "B&W"], ["vintage", "Vintage"], ["faded", "Faded"], ["drama", "Drama"]];
const TFONTS = { bold: '800 {s}px "Bricolage Grotesque", Arial, sans-serif', clean: '600 {s}px Inter, Arial, sans-serif', impact: '400 {s}px "Bebas Neue", Impact, sans-serif', script: '400 {s}px Pacifico, cursive', mono: '500 {s}px "JetBrains Mono", monospace' };
const TCOLORS = ["#ffffff", "#111318", "#ffd23f", "#ff5e62", "#3d7bf0", "#19c37d", "#ff7ad9", "#b18cff"];
function clipAlpha(c, t) {
  let a = 1; const lt = t - c.start;
  if (c.fadeIn > 0) a = Math.min(a, lt / c.fadeIn);
  if (c.fadeOut > 0) a = Math.min(a, (c.start + c.dur - t) / c.fadeOut);
  return clamp(a, 0, 1);
}
const easeOutBack = (p) => { const c1 = 1.70158, c3 = c1 + 1; return 1 + c3 * Math.pow(p - 1, 3) + c1 * Math.pow(p - 1, 2); };
function contrastInk(hex) { const [r, g, b] = hexToRgb(hex); return (0.299 * r + 0.587 * g + 0.114 * b) / 255 > 0.6 ? "#111318" : "#ffffff"; }
function wrapLines(text, maxW) {
  const out = [];
  for (const para of String(text).split("\n")) {
    const words = para.split(/\s+/); let line = "";
    for (const w of words) { const test = line ? line + " " + w : w; if (line && ctx.measureText(test).width > maxW) { out.push(line); line = w; } else line = test; }
    out.push(line);
  }
  return out;
}
function drawText(c, t) {
  const T = c.text; if (!T) return;
  const W = S.W, H = S.H, lt = (S.playing || S.exporting) ? t - c.start : 99; // paused: show the finished look so it can be edited
  const size = T.size * Math.min(W, H) / 540 * 0.9;
  let content = T.content || "", scale = 1, dy = 0, am = 1;
  if (T.anim === "pop") scale = Math.max(0.01, easeOutBack(Math.min(1, lt / 0.45)));
  else if (T.anim === "slide") { const p = Math.min(1, lt / 0.5), e = 1 - Math.pow(1 - p, 3); dy = (1 - e) * H * 0.06; am = e; }
  else if (T.anim === "type") content = content.slice(0, Math.floor(lt * 22));
  else if (T.anim === "bounce") dy = -Math.abs(Math.sin(lt * 4.2)) * H * 0.018;
  else if (T.anim === "glow") am = 0.75 + 0.25 * Math.sin(lt * 5);
  ctx.save(); ctx.globalAlpha *= am;
  ctx.translate(W / 2 + c.x * W, H / 2 + c.y * H + dy); ctx.scale(scale, scale);
  ctx.font = (TFONTS[T.font] || TFONTS.bold).replace("{s}", Math.round(size));
  ctx.textAlign = "center"; ctx.textBaseline = "middle";
  const lines = wrapLines(content, W * 0.86), lh = size * 1.2, total = lh * lines.length;
  lines.forEach((ln, i) => {
    if (!ln) return;
    const y = -total / 2 + lh * (i + 0.5), w = ctx.measureText(ln).width;
    if (T.style === "box") {
      ctx.fillStyle = T.color; ctx.beginPath(); const bx = -w / 2 - size * 0.32, by = y - lh / 2 + size * 0.02, bw = w + size * 0.64, bh = lh - size * 0.04;
      if (ctx.roundRect) ctx.roundRect(bx, by, bw, bh, size * 0.24); else ctx.rect(bx, by, bw, bh); ctx.fill();
      ctx.fillStyle = contrastInk(T.color); ctx.fillText(ln, 0, y + size * 0.04);
    } else if (T.style === "outline") {
      ctx.lineWidth = Math.max(2, size * 0.13); ctx.lineJoin = "round"; ctx.strokeStyle = contrastInk(T.color); ctx.strokeText(ln, 0, y); ctx.fillStyle = T.color; ctx.fillText(ln, 0, y);
    } else if (T.style === "neon") {
      ctx.shadowColor = T.color; ctx.shadowBlur = size * 0.55; ctx.fillStyle = T.color; ctx.fillText(ln, 0, y); ctx.shadowBlur = size * 0.15; ctx.fillStyle = "#ffffff"; ctx.fillText(ln, 0, y); ctx.shadowBlur = 0;
    } else {
      ctx.shadowColor = "rgba(0,0,0,.6)"; ctx.shadowBlur = size * 0.2; ctx.shadowOffsetY = size * 0.05; ctx.fillStyle = T.color; ctx.fillText(ln, 0, y); ctx.shadowBlur = 0; ctx.shadowOffsetY = 0;
    }
  });
  ctx.restore();
}
function addText() {
  pushHistory();
  const id = nid("m"); S.media[id] = { id, type: "text", name: "Text", duration: 4 };
  const c = newClip(S.media[id], null, S.t); c.dur = 4;
  c.text = { content: "Your text here", font: "bold", style: "plain", color: "#ffffff", size: 64, anim: "pop" };
  const vt = S.tracks.filter(k => k.kind === "video"), top = vt[vt.length - 1];
  const fits = (tr) => !S.clips.some(k => k.track === tr.id && k.start < c.start + c.dur - 1e-3 && k.start + k.dur > c.start + 1e-3);
  c.track = top && fits(top) ? top.id : addTrack("video", true);
  S.clips.push(c); S.sel = c.id; renderAll(); openSheet("text");
  setTimeout(() => { const ta = $("#txtIn"); if (ta) { ta.focus(); ta.select(); } }, 260);
}
function openFilters() {
  const c = targetClip("video");
  if (!c || S.media[c.mediaId]?.type === "text") return toast("Select a video or photo clip, then tap Filters");
  S.sel = c.id; renderAll(); openSheet("fx");
}
function textInspector(c) {
  const T = c.text, g = document.createElement("div"); g.className = "grp"; g.dataset.sec = "text";
  g.innerHTML = '<div class="gt"><span>Text</span></div>';
  const ta = document.createElement("textarea"); ta.id = "txtIn"; ta.maxLength = 200; ta.value = T.content; ta.setAttribute("aria-label", "Text");
  let pushed = false;
  ta.addEventListener("input", () => { if (!pushed) { pushHistory(); pushed = true; } T.content = ta.value; dirty = true; });
  ta.addEventListener("change", () => { pushed = false; renderTimeline(); });
  g.appendChild(ta);
  const segOf = (label, key, opts) => {
    const wrap = document.createElement("div"); wrap.style.cssText = "display:flex;flex-direction:column;gap:6px";
    const l = document.createElement("div"); l.style.cssText = "font-size:14px;color:var(--muted)"; l.textContent = label;
    const seg = document.createElement("div"); seg.className = "seg";
    for (const [v, n] of opts) { const b = document.createElement("button"); b.textContent = n; b.className = T[key] === v ? "on" : ""; b.onclick = () => { pushHistory(); T[key] = v; dirty = true; renderInspector(); }; seg.appendChild(b); }
    wrap.append(l, seg); return wrap;
  };
  g.appendChild(segOf("Font", "font", [["bold", "Bold"], ["clean", "Clean"], ["impact", "Impact"], ["script", "Script"], ["mono", "Mono"]]));
  g.appendChild(segOf("Style", "style", [["plain", "Plain"], ["box", "Box"], ["outline", "Outline"], ["neon", "Neon"]]));
  g.appendChild(segOf("Animation", "anim", [["none", "None"], ["pop", "Pop"], ["slide", "Slide"], ["type", "Type"], ["bounce", "Bounce"], ["glow", "Glow"]]));
  const sws = document.createElement("div"); sws.className = "swatches";
  for (const col of TCOLORS) { const b = document.createElement("button"); b.className = "sw" + (T.color === col ? " on" : ""); b.style.background = col; b.setAttribute("aria-label", "Text color " + col); b.onclick = () => { pushHistory(); T.color = col; dirty = true; renderInspector(); }; sws.appendChild(b); }
  g.appendChild(sws);
  g.appendChild(rangeField("Size", "tsR", 16, 160, 1, T.size, v => Math.round(v), v => T.size = v));
  g.appendChild(rangeField("Left/right", "txR", -0.5, 0.5, 0.01, c.x, v => Math.round(v * 100), v => c.x = v));
  g.appendChild(rangeField("Up/down", "tyR", -0.5, 0.5, 0.01, c.y, v => Math.round(v * 100), v => c.y = v));
  const pos = document.createElement("div"); pos.className = "seg";
  for (const [n, y] of [["Top", -0.32], ["Middle", 0], ["Bottom", 0.32]]) { const b = document.createElement("button"); b.textContent = n; b.onclick = () => { pushHistory(); c.x = 0; c.y = y; dirty = true; renderInspector(); }; pos.appendChild(b); }
  g.appendChild(pos);
  return g;
}
function filterInspector(c) {
  const g = document.createElement("div"); g.className = "grp"; g.dataset.sec = "fx";
  g.innerHTML = '<div class="gt"><span>Filters</span></div>';
  const grid = document.createElement("div"); grid.className = "fxgrid";
  for (const [k, n] of FILTER_NAMES) {
    const b = document.createElement("button"); b.className = "fxb" + ((c.filter || "none") === k ? " on" : "");
    const i = document.createElement("i"); i.style.filter = FILTERS[k]; b.append(i, n);
    b.onclick = () => { pushHistory(); c.filter = k; dirty = true; renderTimeline(); renderInspector(); };
    grid.appendChild(b);
  }
  g.appendChild(grid); return g;
}
function fadeInspector(c) {
  const g = document.createElement("div"); g.className = "grp"; g.dataset.sec = "fade";
  g.innerHTML = '<div class="gt"><span>Fade</span></div>';
  const max = Math.max(0.1, Math.min(3, c.dur / 2));
  g.appendChild(rangeField("Fade in", "fiR", 0, max, 0.05, Math.min(c.fadeIn || 0, max), v => v ? v.toFixed(1) + "s" : "Off", v => c.fadeIn = v));
  g.appendChild(rangeField("Fade out", "foR", 0, max, 0.05, Math.min(c.fadeOut || 0, max), v => v ? v.toFixed(1) + "s" : "Off", v => c.fadeOut = v));
  return g;
}

/* ---------------- media import ---------------- */
function addGenMedia(name, fn) { const id = nid("m"); S.media[id] = { id, type: "gen", name, gen: fn, w: 540, h: 960, canvas: document.createElement("canvas") }; S.media[id].canvas.width = 540; S.media[id].canvas.height = 960; return id; }
function loadMediaFile(file) {
  return new Promise((res) => {
    const url = URL.createObjectURL(file);
    const id = nid("m");
    const name = file.name.replace(/\.[^.]+$/, "") || "Clip";
    if (file.type.startsWith("image/")) {
      const img = new Image(); img.onload = () => { S.media[id] = { id, type: "image", name, url, img, w: img.naturalWidth, h: img.naturalHeight, duration: 5 }; res(S.media[id]); };
      img.onerror = () => res(null); img.src = url;
    } else {
      const isAudio = file.type.startsWith("audio/");
      const el = document.createElement(isAudio ? "audio" : "video");
      el.preload = "metadata"; el.muted = true; el.playsInline = true;
      el.onloadedmetadata = () => {
        const fin = (d) => { S.media[id] = { id, type: isAudio ? "audio" : "video", name, url, duration: d, w: el.videoWidth || 0, h: el.videoHeight || 0 }; res(S.media[id]); };
        if (isFinite(el.duration) && el.duration > 0) fin(el.duration);
        else { el.currentTime = 1e7; el.ondurationchange = () => { if (isFinite(el.duration)) { el.ondurationchange = null; fin(el.duration); } }; setTimeout(() => !S.media[id] && fin(10), 3000); }
      };
      el.onerror = () => res(null);
      el.src = url;
    }
  });
}
function mediaAsAudio(m) { // audio-track use of a video file: keep it as its own audio media
  if (m.type !== "video") return m;
  const id = nid("m"); S.media[id] = { ...m, id, type: "audio" }; return S.media[id];
}
function freeTrack(kind, start, dur, prefer) {
  const fits = (tr) => !S.clips.some(c => c.track === tr.id && c.start < start + dur - 1e-3 && c.start + c.dur > start + 1e-3);
  if (prefer && trackOf(prefer)?.kind === kind && fits(trackOf(prefer))) return prefer;
  const t = S.tracks.find(tr => tr.kind === kind && fits(tr));
  return t ? t.id : addTrack(kind, true);
}
function addTrack(kind, silent) {
  const n = S.tracks.filter(t => t.kind === kind).length + 1;
  const tr = { id: nid("t"), kind, name: (kind === "video" ? "V" : "A") + n };
  S.tracks.push(tr); if (!silent) { renderTimeline(); toast(`Added ${kind} track ${tr.name}`); }
  return tr.id;
}
function newClip(m, track, start) {
  const dur = m.type === "gen" ? 8 : (m.duration || 5);
  return { id: nid("c"), mediaId: m.id, track, start, in: 0, dur, volume: 1, muted: false, fit: "contain", scale: 1, x: 0, y: 0, chroma: { on: false, color: "#00b140", strength: 40, soft: 22, bg: null } };
}
async function importFiles(files, asAudio) {
  if (!files.length) return;
  pushHistory();
  let at = S.t; let added = 0;
  const preferTrack = S.sel ? clipById(S.sel)?.track : null;
  for (const f of files) {
    let m = await loadMediaFile(f);
    if (!m) { toast(`Couldn't open ${f.name}. Try an MP4, WebM, MOV, JPG, PNG or MP3.`); continue; }
    if (asAudio) m = mediaAsAudio(m);
    else if (m.type === "audio") { m = m; }
    const kind = m.type === "audio" ? "audio" : "video";
    const c = newClip(m, null, at);
    c.track = freeTrack(kind, at, c.dur, preferTrack);
    S.clips.push(c); S.sel = c.id; at += c.dur; added++;
  }
  if (added) { renderAll(); toast(added === 1 ? "Clip added at the playhead" : `${added} clips added`); }
}

/* ---------------- element pool + audio ---------------- */
let actx = null, master = null, recDest = null;
function ensureAudio() {
  if (actx) { if (actx.state === "suspended") actx.resume(); return; }
  try {
    actx = new (window.AudioContext || window.webkitAudioContext)();
    master = actx.createGain(); master.connect(actx.destination);
    recDest = actx.createMediaStreamDestination(); master.connect(recDest);
    for (const el of els.values()) wireAudio(el);
  } catch (e) { actx = null; }
}
function wireAudio(el) {
  if (!actx || el._gain || el._noAudio) return;
  try { const s = actx.createMediaElementSource(el); const g = actx.createGain(); s.connect(g); g.connect(master); el._gain = g; } catch (e) { }
}
function setVol(el, v) {
  if (el._gain) { el._gain.gain.value = v; el.volume = 1; } else el.volume = clamp(v, 0, 1);
}
function getEl(key, m, muted) {
  let el = els.get(key);
  if (el) return el;
  el = document.createElement(m.type === "audio" ? "audio" : "video");
  el.src = m.url; el.preload = "auto"; el.playsInline = true; el.setAttribute("playsinline", "");
  el.crossOrigin = "anonymous";
  if (muted) { el.muted = true; el._noAudio = true; el.loop = true; } else { el.muted = false; el.volume = 0; }
  el.addEventListener("seeked", () => dirty = true);
  el.addEventListener("loadeddata", () => dirty = true);
  $("#mediaPool").appendChild(el);
  els.set(key, el); if (!muted) wireAudio(el);
  return el;
}
function cleanupEls() {
  const live = new Set();
  for (const c of S.clips) { live.add("c:" + c.id); if (c.chroma.bg) live.add("b:" + c.id); }
  for (const [k, el] of els) if (!live.has(k)) { el.pause(); el.remove(); els.delete(k); }
}
function unlockAll() { // iOS: start every element from the user's tap so later play() calls are allowed
  for (const el of els.values()) {
    if (!el.paused) continue;
    setVol(el, 0);
    const p = el.play(); if (p) p.then(() => { if (!el._active) el.pause(); }).catch(() => { });
  }
}

/* ---------------- render ---------------- */
function fitRect(sw, sh, c, W, H, mode) {
  const s = (mode === "cover" ? Math.max(W / sw, H / sh) : Math.min(W / sw, H / sh)) * (c ? c.scale : 1);
  const dw = sw * s, dh = sh * s;
  return [(W - dw) / 2 + (c ? c.x * W : 0), (H - dh) / 2 + (c ? c.y * H : 0), dw, dh];
}
function sourceFor(m, el, local) {
  if (m.type === "image") return [m.img, m.w, m.h];
  if (m.type === "gen") { const g = m.canvas.getContext("2d"); m.gen(g, m.w, m.h, local); return [m.canvas, m.w, m.h]; }
  if (!el || el.readyState < 2) return null;
  return [el, el.videoWidth || m.w || 16, el.videoHeight || m.h || 9];
}
function hexToRgb(h) { const n = parseInt(h.slice(1), 16); return [(n >> 16) & 255, (n >> 8) & 255, n & 255]; }
function drawKeyed(src, sw, sh, rect, ch, quality) {
  const [dx, dy, dw, dh] = rect;
  const vx = Math.max(0, dx), vy = Math.max(0, dy), vx2 = Math.min(S.W, dx + dw), vy2 = Math.min(S.H, dy + dh);
  if (vx2 <= vx || vy2 <= vy) return;
  const q = quality, kw = Math.max(1, Math.round((vx2 - vx) * q)), kh = Math.max(1, Math.round((vy2 - vy) * q));
  if (kc.width !== kw || kc.height !== kh) { kc.width = kw; kc.height = kh; } else kctx.clearRect(0, 0, kw, kh);
  kctx.drawImage(src, (dx - vx) * q, (dy - vy) * q, dw * q, dh * q);
  const img = kctx.getImageData(0, 0, kw, kh), d = img.data;
  const [kr, kg, kb] = hexToRgb(ch.color);
  const kcb = -0.1687 * kr - 0.3313 * kg + 0.5 * kb, kcr = 0.5 * kr - 0.4187 * kg - 0.0813 * kb;
  const thr = ch.strength, soft = Math.max(1, ch.soft), dom = kg >= kr && kg >= kb ? 1 : (kb >= kr ? 2 : 0);
  for (let i = 0; i < d.length; i += 4) {
    const r = d[i], g = d[i + 1], b = d[i + 2];
    const cb = -0.1687 * r - 0.3313 * g + 0.5 * b - kcb, cr = 0.5 * r - 0.4187 * g - 0.0813 * b - kcr;
    const dist = Math.sqrt(cb * cb + cr * cr);
    if (dist < thr) { d[i + 3] = 0; continue; }
    if (dist < thr + soft) d[i + 3] = d[i + 3] * (dist - thr) / soft;
    if (dist < thr + soft * 2.5) { // spill suppression
      if (dom === 1) d[i + 1] = Math.min(g, Math.max(r, b));
      else if (dom === 2) d[i + 2] = Math.min(b, Math.max(r, g));
      else d[i] = Math.min(r, Math.max(g, b));
    }
  }
  kctx.putImageData(img, 0, 0);
  ctx.drawImage(kc, vx, vy, vx2 - vx, vy2 - vy);
}
let pickSkip = null;
function render() {
  const t = S.t, W = S.W, H = S.H;
  ctx.globalAlpha = 1; ctx.fillStyle = "#000"; ctx.fillRect(0, 0, W, H);
  const vOrder = S.tracks.filter(x => x.kind === "video").map(x => x.id);
  const active = S.clips.filter(c => t >= c.start && t < c.start + c.dur);
  const vis = active.filter(c => kindOfClip(c) === "video").sort((a, b) => vOrder.indexOf(a.track) - vOrder.indexOf(b.track) || a.start - b.start);
  const q = S.exporting ? 1 : (S.playing ? 0.5 : 1);
  for (const c of vis) {
    const m = S.media[c.mediaId]; if (!m) continue;
    const alpha = clipAlpha(c, t); if (alpha <= 0) continue;
    ctx.globalAlpha = alpha;
    if (m.type === "text") { drawText(c, t); ctx.globalAlpha = 1; continue; }
    const local = c.in + (t - c.start);
    const el = m.type === "video" ? els.get("c:" + c.id) : null;
    const s = sourceFor(m, el, local); if (!s) { ctx.globalAlpha = 1; continue; }
    const keyOn = c.chroma.on && pickSkip !== c.id;
    if (keyOn && c.chroma.bg) {
      const bm = S.media[c.chroma.bg];
      if (bm) { const bel = bm.type === "video" ? els.get("b:" + c.id) : null; const bs = sourceFor(bm, bel, t - c.start); if (bs) ctx.drawImage(bs[0], ...fitRect(bs[1], bs[2], null, W, H, "cover")); }
    }
    const rect = fitRect(s[1], s[2], c, W, H, c.fit);
    ctx.filter = FILTERS[c.filter] || "none";
    if (keyOn) drawKeyed(s[0], s[1], s[2], rect, c.chroma, q);
    else ctx.drawImage(s[0], ...rect);
    ctx.filter = "none"; ctx.globalAlpha = 1;
  }
}

/* ---------------- sync media elements to timeline ---------------- */
function syncEls() {
  const t = S.t; const want = new Set();
  for (const c of S.clips) {
    const m = S.media[c.mediaId]; if (!m) continue;
    const isActive = t >= c.start && t < c.start + c.dur;
    const soon = !isActive && c.start > t && c.start - t < 1.2;
    if (m.type === "video" || m.type === "audio") {
      const el = getEl("c:" + c.id, m, false);
      const desired = c.in + (t - c.start);
      if (isActive) {
        want.add(el); el._active = true;
        setVol(el, c.muted ? 0 : c.volume * clipAlpha(c, t));
        if (S.playing) {
          if (el.paused) { el.currentTime = desired; el.play().catch(() => { }); }
          else if (Math.abs(el.currentTime - desired) > 0.3) el.currentTime = desired;
        } else {
          if (!el.paused) el.pause();
          if (!el.seeking && Math.abs(el.currentTime - desired) > 0.035) el.currentTime = desired;
        }
      } else if (soon && el.paused && !el.seeking && Math.abs(el.currentTime - c.in) > 0.1) el.currentTime = c.in;
    }
    if (c.chroma.on && c.chroma.bg) {
      const bm = S.media[c.chroma.bg];
      if (bm && bm.type === "video") {
        const bel = getEl("b:" + c.id, bm, true);
        if (isActive) {
          want.add(bel); bel._active = true;
          const bd = bel.duration && isFinite(bel.duration) ? bel.duration : 1e9;
          const desired = (t - c.start) % bd;
          if (S.playing) { if (bel.paused) { bel.currentTime = desired; bel.play().catch(() => { }); } }
          else { if (!bel.paused) bel.pause(); if (!bel.seeking && Math.abs(bel.currentTime - desired) > 0.035) bel.currentTime = desired; }
        }
      }
    }
  }
  for (const el of els.values()) if (!want.has(el)) { el._active = false; if (!el.paused) el.pause(); setVol(el, 0); }
}

/* ---------------- playback loop ---------------- */
let clock0 = 0, t0 = 0, endAt = Infinity, onEnd = null;
function play(fromGesture) {
  const dur = projectDur(); if (!dur) { toast("Add a clip first"); return; }
  if (S.t >= dur - 0.02) S.t = 0;
  if (fromGesture) { ensureAudio(); unlockAll(); }
  S.playing = true; clock0 = performance.now(); t0 = S.t; endAt = dur;
  $("#playBtn").innerHTML = ICON.pause; $("#playBtn").setAttribute("aria-label", "Pause");
}
function pause() {
  S.playing = false; $("#playBtn").innerHTML = ICON.play; $("#playBtn").setAttribute("aria-label", "Play");
  for (const el of els.values()) el.pause();
  dirty = true;
}
function seek(t) { S.t = clamp(t, 0, Math.max(projectDur(), 0)); if (S.playing) { clock0 = performance.now(); t0 = S.t; } dirty = true; }
function loop(now) {
  if (S.playing) {
    S.t = t0 + (now - clock0) / 1000;
    if (S.t >= endAt) { S.t = endAt; pause(); if (onEnd) { const f = onEnd; onEnd = null; f(); } }
    dirty = true;
  }
  if (dirty) {
    dirty = false; syncEls(); render(); updatePlayhead();
  }
  requestAnimationFrame(loop);
}

/* ---------------- timeline UI ---------------- */
const tlInner = $("#tlInner"), tlScroll = $("#tlScroll");
let playheadEl = null;
function renderTimeline() {
  const dur = projectDur();
  const width = Math.max((dur + 12) * S.zoom, tlScroll.clientWidth - LBL_W);
  tlInner.style.width = (width + LBL_W) + "px";
  tlInner.innerHTML = "";
  // ruler
  const ruler = document.createElement("div"); ruler.className = "ruler";
  ruler.innerHTML = `<div class="lbl">sec</div>`;
  const rl = document.createElement("div"); rl.className = "lane"; rl.id = "rulerLane";
  const step = S.zoom >= 90 ? 1 : S.zoom >= 40 ? 2 : S.zoom >= 18 ? 5 : 10;
  const frag = document.createDocumentFragment();
  for (let s = 0; s * S.zoom < width; s += step) {
    const tk = document.createElement("div"); tk.className = "tick"; tk.style.left = s * S.zoom + "px"; tk.textContent = s >= 60 ? `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}` : s + "s"; frag.appendChild(tk);
    if (step > 1 || S.zoom >= 90) { const mt = document.createElement("div"); mt.className = "tick minor"; mt.style.left = (s + step / 2) * S.zoom + "px"; frag.appendChild(mt); }
  }
  rl.appendChild(frag); ruler.appendChild(rl); tlInner.appendChild(ruler);
  // rows: video tracks top (highest on top), then audio
  const vt = S.tracks.filter(t => t.kind === "video").reverse(), at = S.tracks.filter(t => t.kind === "audio");
  for (const tr of [...vt, ...at]) {
    const row = document.createElement("div"); row.className = "row " + (tr.kind === "video" ? "v" : "a"); row.dataset.track = tr.id;
    row.innerHTML = `<div class="lbl">${tr.kind === "video" ? ICON.film : ICON.note}<span>${tr.name}</span></div>`;
    const lane = document.createElement("div"); lane.className = "lane";
    for (const c of S.clips.filter(c => c.track === tr.id)) lane.appendChild(clipEl(c));
    row.appendChild(lane); tlInner.appendChild(row);
  }
  playheadEl = document.createElement("div"); playheadEl.className = "playhead"; tlInner.appendChild(playheadEl);
  $("#tcDur").textContent = fmt(dur);
  $("#startEmpty").hidden = S.clips.length > 0; cv.style.visibility = S.clips.length ? "visible" : "hidden";
  updatePlayhead(); updateToolState();
}
function clipEl(c) {
  const m = S.media[c.mediaId];
  const el = document.createElement("div");
  el.className = "clip" + (kindOfClip(c) === "audio" ? " a" : "") + (m?.type === "text" ? " t" : "") + (c.filter && c.filter !== "none" ? " fx" : "") + (c.chroma.on ? " k" : "") + (S.sel === c.id ? " sel" : "") + (c.muted ? " muted" : "");
  el.dataset.id = c.id;
  placeClip(el, c);
  const nm = document.createElement("span"); nm.className = "nm"; nm.textContent = m?.type === "text" ? "T · " + (c.text?.content || "Text") : (c.chroma.on ? "Keyed · " : "") + (m ? m.name : "Missing media"); el.appendChild(nm);
  if ((m?.type === "video" || m?.type === "audio") && (c.volume !== 1 || c.muted)) { const v = document.createElement("span"); v.className = "vol"; v.textContent = c.muted ? "muted" : Math.round(c.volume * 100) + "%"; el.appendChild(v); }
  el.insertAdjacentHTML("beforeend", '<span class="h l"></span><span class="h r"></span>');
  return el;
}
function placeClip(el, c) { el.style.left = c.start * S.zoom + "px"; el.style.width = Math.max(14, c.dur * S.zoom) + "px"; }
function updatePlayhead() {
  if (!playheadEl) return;
  const x = LBL_W + S.t * S.zoom; playheadEl.style.left = x + "px";
  $("#tcNow").textContent = fmt(S.t);
  if (S.playing) {
    const vw = tlScroll.clientWidth;
    if (x > tlScroll.scrollLeft + vw * 0.8 || x < tlScroll.scrollLeft + LBL_W) tlScroll.scrollLeft = x - LBL_W - vw * 0.2;
  }
}
function select(id) {
  S.sel = id;
  for (const el of tlInner.querySelectorAll(".clip")) el.classList.toggle("sel", el.dataset.id === id);
  renderInspector(); updateToolState();
}

// ruler scrubbing
tlInner.addEventListener("pointerdown", (e) => {
  const rl = e.target.closest("#rulerLane");
  if (rl) {
    e.preventDefault(); rl.setPointerCapture(e.pointerId);
    const move = (ev) => seek((ev.clientX - rl.getBoundingClientRect().left) / S.zoom);
    move(e);
    rl.onpointermove = move; rl.onpointerup = rl.onpointercancel = () => { rl.onpointermove = null; };
    return;
  }
  const ce = e.target.closest(".clip"); if (!ce) return;
  startClipDrag(e, ce);
});
// tap on empty lane = seek + deselect
let laneDown = null;
tlScroll.addEventListener("pointerdown", (e) => { if (e.target.classList.contains("lane") && e.target.id !== "rulerLane") laneDown = [e.clientX, e.clientY, tlScroll.scrollLeft]; });
tlScroll.addEventListener("pointerup", (e) => {
  if (!laneDown) return; const [x, y, sl] = laneDown; laneDown = null;
  if (Math.abs(e.clientX - x) < 6 && Math.abs(e.clientY - y) < 6 && Math.abs(tlScroll.scrollLeft - sl) < 4 && e.target.classList.contains("lane")) {
    seek((e.clientX - e.target.getBoundingClientRect().left) / S.zoom); select(null); closeSheet();
  }
});

function snapPoints(exceptId) {
  const p = [0, S.t];
  for (const c of S.clips) if (c.id !== exceptId) p.push(c.start, c.start + c.dur);
  return p;
}
function snap(v, pts) { const tol = 8 / S.zoom; let best = v, bd = tol; for (const p of pts) { const d = Math.abs(p - v); if (d < bd) { bd = d; best = p; } } return best; }

function startClipDrag(e, ce) {
  const c = clipById(ce.dataset.id); if (!c) return;
  e.preventDefault();
  const wasSel = S.sel === c.id;
  if (!wasSel) select(c.id);
  const mode = e.target.classList.contains("l") ? "l" : e.target.classList.contains("r") ? "r" : "move";
  const x0 = e.clientX, y0 = e.clientY, o = { start: c.start, in: c.in, dur: c.dur, track: c.track };
  const m = S.media[c.mediaId], sd = srcDur(m), kind = kindOfClip(c);
  const pts = snapPoints(c.id);
  let moved = false;
  ce.setPointerCapture(e.pointerId);
  ce.onpointermove = (ev) => {
    const dx = ev.clientX - x0, dy = ev.clientY - y0;
    if (!moved && Math.abs(dx) < 4 && Math.abs(dy) < 4) return;
    if (!moved) { moved = true; history.push(JSON.stringify({ tracks: S.tracks, clips: S.clips.map(k => k.id === c.id ? { ...k, ...o, chroma: { ...k.chroma } } : k) })); $("#undoBtn").disabled = false; }
    const dt = dx / S.zoom;
    if (mode === "move") {
      let ns = Math.max(0, o.start + dt);
      const sEnd = snap(ns + c.dur, pts) - c.dur, sStart = snap(ns, pts);
      ns = Math.abs(sStart - ns) <= Math.abs(sEnd - ns) ? sStart : sEnd;
      c.start = Math.max(0, ns);
      const under = document.elementFromPoint(ev.clientX, ev.clientY)?.closest(".row[data-track]");
      if (under && under.dataset.track !== c.track && trackOf(under.dataset.track)?.kind === kind) {
        c.track = under.dataset.track; under.querySelector(".lane").appendChild(ce);
      }
    } else if (mode === "l") {
      let ns = snap(o.start + dt, pts);
      let delta = ns - o.start;
      delta = clamp(delta, -o.in, o.dur - 0.1); if (o.start + delta < 0) delta = -o.start;
      c.start = o.start + delta; c.in = o.in + delta; c.dur = o.dur - delta;
    } else {
      let ne = snap(o.start + o.dur + dt, pts);
      c.dur = clamp(ne - o.start, 0.1, sd - o.in);
    }
    placeClip(ce, c); dirty = true;
    $("#tlInfo").textContent = mode === "move" ? `Start ${fmt(c.start)}` : `Length ${fmtShort(c.dur)}`;
  };
  ce.onpointerup = ce.onpointercancel = () => {
    ce.onpointermove = null;
    if (moved) { renderTimeline(); renderInspector(); }
    else if (wasSel && mode === "move") openSheet();
    $("#tlInfo").textContent = "Drag clips to move · drag edges to trim";
  };
}
tlScroll.addEventListener("wheel", (e) => { if (e.ctrlKey || e.metaKey) { e.preventDefault(); zoomBy(e.deltaY < 0 ? 1.15 : 1 / 1.15); } }, { passive: false });
function zoomBy(f) { S.zoom = clamp(S.zoom * f, 8, 240); renderTimeline(); }
$("#zoomIn").onclick = () => zoomBy(1.35); $("#zoomOut").onclick = () => zoomBy(1 / 1.35);

/* ---------------- tools ---------------- */
const TOOLS = [
  { id: "addv", label: "Add video", icon: ICON.addv, run: () => $("#fVideo").click() },
  { id: "adda", label: "Add audio", icon: ICON.adda, run: () => $("#fAudio").click() },
  { div: 1 },
  { id: "split", label: "Cut", icon: ICON.split, run: splitAtPlayhead, needsClip: 1 },
  { id: "del", label: "Delete", icon: ICON.del, run: deleteSel, needsSel: 1, cls: "warn" },
  { id: "dup", label: "Duplicate", icon: ICON.dup, run: duplicateSel, needsSel: 1 },
  { id: "vol", label: "Volume", icon: ICON.vol, run: () => { if (!S.sel) return toast("Select a clip first"); openSheet("vol"); }, needsSel: 1 },
  { id: "txt", label: "Text", icon: ICON.text, run: () => addText(), cls: "txt" },
  { id: "fx", label: "Filters", icon: ICON.fx, run: () => openFilters(), cls: "fx" },
  { id: "key", label: "Green screen", icon: ICON.key, run: greenScreen, cls: "key", needsClip: 1 },
  { id: "adj", label: "Adjust", icon: ICON.adj, run: () => { if (!S.sel) return toast("Select a clip first"); openSheet(); }, needsSel: 1 },
  { div: 1 },
  { id: "vtr", label: "Video track", icon: ICON.vtrack, run: () => { pushHistory(); addTrack("video"); } },
  { id: "atr", label: "Audio track", icon: ICON.atrack, run: () => { pushHistory(); addTrack("audio"); } },
  { id: "new", label: "New project", icon: ICON.newp, run: newProject },
];
function buildTools() {
  const bar = $("#tools"); bar.innerHTML = "";
  for (const t of TOOLS) {
    if (t.div) { const d = document.createElement("span"); d.className = "div"; bar.appendChild(d); continue; }
    const b = document.createElement("button"); b.className = "tool " + (t.cls || ""); b.id = "tool-" + t.id;
    b.innerHTML = `<span class="ti">${t.icon}</span><span>${t.label}</span>`; b.onclick = t.run; bar.appendChild(b);
  }
}
function targetClip(kind) {
  if (S.sel) { const c = clipById(S.sel); if (c && (!kind || kindOfClip(c) === kind)) return c; }
  const vOrder = S.tracks.map(x => x.id);
  const under = S.clips.filter(c => S.t >= c.start && S.t < c.start + c.dur && (!kind || kindOfClip(c) === kind)).sort((a, b) => vOrder.indexOf(b.track) - vOrder.indexOf(a.track));
  return under[0] || null;
}
function updateToolState() {
  const hasSel = !!S.sel;
  for (const t of TOOLS) { if (!t.id) continue; const b = $("#tool-" + t.id); if (!b) continue; if (t.needsSel) b.disabled = !hasSel; }
  for (const b of document.querySelectorAll(".tool")) b.style.opacity = b.disabled ? .4 : 1;
}
function splitAtPlayhead() {
  const c = S.sel ? clipById(S.sel) : targetClip();
  if (!c) return toast("Move the playhead over a clip, then tap Cut");
  const t = S.t;
  if (t <= c.start + 0.05 || t >= c.start + c.dur - 0.05) return toast("Put the playhead inside the clip to cut it");
  pushHistory();
  const left = t - c.start;
  const n = { ...c, id: nid("c"), chroma: { ...c.chroma }, text: c.text ? { ...c.text } : undefined, start: t, in: c.in + left, dur: c.dur - left };
  c.dur = left; S.clips.push(n); S.sel = n.id;
  renderAll(); toast("Cut at " + fmt(t));
}
function deleteSel() {
  if (!S.sel) return; pushHistory();
  S.clips = S.clips.filter(c => c.id !== S.sel); S.sel = null;
  cleanupEls(); closeSheet(); renderAll(); seek(Math.min(S.t, projectDur()));
}
function duplicateSel() {
  const c = clipById(S.sel); if (!c) return; pushHistory();
  const st = c.start + c.dur;
  const n = { ...c, id: nid("c"), chroma: { ...c.chroma }, text: c.text ? { ...c.text } : undefined, start: st };
  n.track = freeTrack(kindOfClip(c), st, c.dur, c.track);
  S.clips.push(n); S.sel = n.id; renderAll();
}
let bgTarget = null;
function greenScreen() {
  const c = targetClip("video");
  if (!c) return toast("Select a video or photo clip, then tap Green screen");
  pushHistory();
  if (S.sel !== c.id) S.sel = c.id;
  c.chroma.on = true;
  renderAll(); openSheet("key");
  bgTarget = c.id; $("#fBg").click();
  toast("Green removed. Pick a background image or video (or cancel to show the track below).", 4000);
}
let newArm = 0;
function newProject() {
  const b = $("#tool-new span");
  if (Date.now() - newArm > 2500) { newArm = Date.now(); b.textContent = "Tap again"; setTimeout(() => b.textContent = "New project", 2500); return; }
  newArm = 0; b.textContent = "New project";
  pushHistory(); pause();
  S.clips = []; S.tracks = []; addTrack("video", true); addTrack("video", true); addTrack("audio", true);
  S.sel = null; S.t = 0; cleanupEls(); closeSheet(); renderAll(); toast("Fresh project. Tap Add video to start.");
}

/* ---------------- inspector ---------------- */
const insp = $("#insp");
function openSheet(focus) { renderInspector(); insp.classList.add("open"); if (focus) setTimeout(() => insp.querySelector(`[data-sec="${focus}"]`)?.scrollIntoView({ block: "nearest", behavior: "smooth" }), 50); }
function closeSheet() { insp.classList.remove("open"); }
function rangeField(label, id, min, max, step, val, fmtv, oninput) {
  const w = document.createElement("label"); w.className = "field"; w.htmlFor = id;
  w.innerHTML = `<span>${label}</span><input type="range" id="${id}" min="${min}" max="${max}" step="${step}"><output></output>`;
  const inp = w.querySelector("input"), out = w.querySelector("output");
  inp.value = val; out.textContent = fmtv(val);
  let pushed = false;
  inp.addEventListener("input", () => { if (!pushed) { pushHistory(); pushed = true; } const v = parseFloat(inp.value); out.textContent = fmtv(v); oninput(v); dirty = true; });
  inp.addEventListener("change", () => { pushed = false; renderTimeline(); });
  return w;
}
function renderInspector() {
  insp.innerHTML = "";
  const c = clipById(S.sel);
  const head = document.createElement("div"); head.style.cssText = "display:flex;align-items:flex-start;gap:8px";
  if (!c) {
    head.innerHTML = `<div style="flex:1"><h3>Clip settings</h3><div class="empty" style="margin-top:6px">Select a clip on the timeline to change its volume, size, position or green screen.</div></div>`;
    insp.appendChild(head); return;
  }
  const m = S.media[c.mediaId]; const kind = kindOfClip(c);
  const tdiv = document.createElement("div"); tdiv.style.flex = "1"; tdiv.style.minWidth = "0";
  const h3 = document.createElement("h3"); h3.textContent = m ? m.name : "Clip";
  const sub = document.createElement("div"); sub.className = "sub";
  sub.textContent = `${trackOf(c.track)?.name || ""} · starts ${fmt(c.start)} · ${fmtShort(c.dur)}`;
  tdiv.append(h3, sub);
  const close = document.createElement("button"); close.className = "btn ghost sheet-close"; close.textContent = "Done"; close.onclick = closeSheet;
  head.append(tdiv, close); insp.appendChild(head);

  if (m && (m.type === "video" || m.type === "audio")) {
    const g = document.createElement("div"); g.className = "grp"; g.dataset.sec = "vol";
    const gt = document.createElement("div"); gt.className = "gt"; gt.innerHTML = "<span>Sound</span>";
    const mute = document.createElement("button"); mute.className = "switch"; mute.setAttribute("role", "switch"); mute.setAttribute("aria-label", "Mute clip"); mute.setAttribute("aria-checked", String(c.muted));
    mute.onclick = () => { pushHistory(); c.muted = !c.muted; mute.setAttribute("aria-checked", String(c.muted)); dirty = true; renderTimeline(); };
    const ml = document.createElement("span"); ml.style.cssText = "display:flex;align-items:center;gap:8px;text-transform:none;letter-spacing:0;font-weight:500"; ml.append("Mute", mute);
    gt.appendChild(ml); g.appendChild(gt);
    g.appendChild(rangeField("Volume", "volR", 0, 2, 0.01, c.volume, v => Math.round(v * 100) + "%", v => { c.volume = v; }));
    const qb = document.createElement("div"); qb.className = "seg";
    for (const [lbl, v] of [["25%", .25], ["50%", .5], ["100%", 1], ["150%", 1.5]]) { const b = document.createElement("button"); b.textContent = lbl; b.className = Math.abs(c.volume - v) < .01 ? "on" : ""; b.onclick = () => { pushHistory(); c.volume = v; c.muted = false; dirty = true; renderTimeline(); renderInspector(); }; qb.appendChild(b); }
    g.appendChild(qb);
    insp.appendChild(g);
  }
  if (m?.type === "text") insp.appendChild(textInspector(c));
  if (kind === "video" && m?.type !== "text") insp.appendChild(filterInspector(c));
  if (kind === "video" && m?.type !== "text") {
    const g = document.createElement("div"); g.className = "grp"; g.dataset.sec = "frame";
    g.innerHTML = `<div class="gt"><span>Frame</span></div>`;
    const seg = document.createElement("div"); seg.className = "seg";
    for (const [lbl, v] of [["Fit", "contain"], ["Fill", "cover"]]) { const b = document.createElement("button"); b.textContent = lbl; b.className = c.fit === v ? "on" : ""; b.onclick = () => { pushHistory(); c.fit = v; dirty = true; renderInspector(); }; seg.appendChild(b); }
    g.appendChild(seg);
    g.appendChild(rangeField("Size", "scR", 0.2, 3, 0.01, c.scale, v => Math.round(v * 100) + "%", v => c.scale = v));
    g.appendChild(rangeField("Left/right", "xR", -1, 1, 0.01, c.x, v => Math.round(v * 100), v => c.x = v));
    g.appendChild(rangeField("Up/down", "yR", -1, 1, 0.01, c.y, v => Math.round(v * 100), v => c.y = v));
    const rs = document.createElement("button"); rs.className = "btn ghost"; rs.textContent = "Reset position";
    rs.onclick = () => { pushHistory(); Object.assign(c, { scale: 1, x: 0, y: 0, fit: "contain" }); dirty = true; renderInspector(); };
    g.appendChild(rs); insp.appendChild(g);

    // green screen
    const k = document.createElement("div"); k.className = "grp"; k.dataset.sec = "key";
    const kt = document.createElement("div"); kt.className = "gt"; kt.innerHTML = "<span>Green screen</span>";
    const sw = document.createElement("button"); sw.className = "switch"; sw.setAttribute("role", "switch"); sw.setAttribute("aria-label", "Green screen"); sw.setAttribute("aria-checked", String(c.chroma.on));
    sw.onclick = () => { pushHistory(); c.chroma.on = !c.chroma.on; dirty = true; renderTimeline(); renderInspector(); };
    kt.appendChild(sw); k.appendChild(kt);
    if (c.chroma.on) {
      const sws = document.createElement("div"); sws.className = "swatches";
      sws.insertAdjacentHTML("beforeend", `<span style="font-size:14.5px;width:70px">Remove</span>`);
      for (const [nm, col] of [["Green", "#00b140"], ["Blue", "#0047bb"]]) {
        const b = document.createElement("button"); b.className = "sw" + (c.chroma.color.toLowerCase() === col ? " on" : ""); b.style.background = col; b.title = nm; b.setAttribute("aria-label", "Remove " + nm.toLowerCase());
        b.onclick = () => { pushHistory(); c.chroma.color = col; dirty = true; renderInspector(); }; sws.appendChild(b);
      }
      const cur = document.createElement("span"); cur.className = "sw on"; cur.style.background = c.chroma.color; cur.title = "Current color";
      const pick = document.createElement("button"); pick.className = "btn"; pick.textContent = "Pick from video";
      pick.onclick = () => startPick(c.id);
      sws.append(cur, pick); k.appendChild(sws);
      k.appendChild(rangeField("Strength", "stR", 5, 110, 1, c.chroma.strength, v => Math.round(v), v => c.chroma.strength = v));
      k.appendChild(rangeField("Edge", "sfR", 1, 60, 1, c.chroma.soft, v => Math.round(v), v => c.chroma.soft = v));
      const bg = document.createElement("div"); bg.className = "bgbox";
      const bm = c.chroma.bg && S.media[c.chroma.bg];
      const bn = document.createElement("span"); bn.className = "bn"; bn.textContent = bm ? "Background: " + bm.name : "Background: tracks below";
      const up = document.createElement("button"); up.className = "btn"; up.textContent = bm ? "Replace" : "Upload";
      up.onclick = () => { bgTarget = c.id; $("#fBg").click(); };
      bg.append(bn, up);
      if (bm) { const rm = document.createElement("button"); rm.className = "btn ghost"; rm.textContent = "Remove"; rm.onclick = () => { pushHistory(); c.chroma.bg = null; cleanupEls(); dirty = true; renderInspector(); }; bg.appendChild(rm); }
      k.appendChild(bg);
    } else {
      const p = document.createElement("div"); p.className = "empty"; p.textContent = "Turn on to remove the green background and put your own image or video behind the person.";
      k.appendChild(p);
    }
    insp.appendChild(k);
  }
  insp.appendChild(fadeInspector(c));
  const g = document.createElement("div"); g.className = "grp";
  const rb = document.createElement("div"); rb.className = "row-btns";
  const cut = document.createElement("button"); cut.className = "btn"; cut.textContent = "Cut at playhead"; cut.onclick = splitAtPlayhead;
  const del = document.createElement("button"); del.className = "btn"; del.style.color = "var(--danger)"; del.textContent = "Delete clip"; del.onclick = deleteSel;
  rb.append(cut, del); g.appendChild(rb); insp.appendChild(g);
}

/* eyedropper */
let picking = null;
function startPick(id) { picking = id; $("#previewBox").classList.add("picking"); $("#pickHint").hidden = false; closeSheet(); pause(); }
cv.addEventListener("pointerdown", (e) => {
  if (!picking) return;
  const r = cv.getBoundingClientRect();
  const x = Math.floor((e.clientX - r.left) / r.width * S.W), y = Math.floor((e.clientY - r.top) / r.height * S.H);
  pickSkip = picking; syncEls(); render(); pickSkip = null;
  const d = ctx.getImageData(clamp(x, 0, S.W - 1), clamp(y, 0, S.H - 1), 1, 1).data;
  const c = clipById(picking);
  if (c) { pushHistory(); c.chroma.color = "#" + [d[0], d[1], d[2]].map(v => v.toString(16).padStart(2, "0")).join(""); }
  picking = null; $("#previewBox").classList.remove("picking"); $("#pickHint").hidden = true;
  dirty = true; openSheet("key"); toast("Color picked");
});

/* ---------------- file inputs ---------------- */
$("#fVideo").onchange = async (e) => { const f = [...e.target.files]; e.target.value = ""; await importFiles(f, false); };
$("#fAudio").onchange = async (e) => { const f = [...e.target.files]; e.target.value = ""; await importFiles(f, true); };
$("#fBg").onchange = async (e) => {
  const f = e.target.files[0]; e.target.value = ""; if (!f || !bgTarget) return;
  const m = await loadMediaFile(f); const c = clipById(bgTarget); bgTarget = null;
  if (!m || !c) return toast("Couldn't open that file. Try a JPG, PNG, MP4 or WebM.");
  if (m.type === "audio") return toast("Pick an image or a video for the background");
  pushHistory(); c.chroma.bg = m.id; c.chroma.on = true;
  els.get("b:" + c.id)?.remove(); els.delete("b:" + c.id);
  dirty = true; renderInspector(); renderTimeline(); toast("Background set");
};

/* ---------------- transport ---------------- */
$("#playBtn").onclick = () => S.playing ? pause() : play(true);
$("#undoBtn").onclick = undo;
$("#aspect").onchange = (e) => setAspect(e.target.value);
function setAspect(a) { S.aspect = a; [S.W, S.H] = ASPECTS[a]; cv.width = S.W; cv.height = S.H; fitCanvas(); dirty = true; }
function fitCanvas() { const b = $("#previewBox"); const bw = b.clientWidth - 20, bh = b.clientHeight - 20; if (bw <= 0 || bh <= 0) return; const s = Math.min(bw / S.W, bh / S.H); cv.style.width = Math.floor(S.W * s) + "px"; cv.style.height = Math.floor(S.H * s) + "px"; }
new ResizeObserver(fitCanvas).observe($("#previewBox"));
document.addEventListener("keydown", (e) => {
  if (e.target.closest("input,select,textarea") || !$("#modal").hidden || !$("#edit").offsetParent) return;
  if (e.code === "Space") { e.preventDefault(); S.playing ? pause() : play(true); }
  else if ((e.key === "z" || e.key === "Z") && (e.metaKey || e.ctrlKey)) { e.preventDefault(); undo(); }
  else if (e.key === "s" || e.key === "S") splitAtPlayhead();
  else if (e.key === "Delete" || e.key === "Backspace") deleteSel();
  else if (e.key === "ArrowLeft") seek(S.t - 1 / FPS);
  else if (e.key === "ArrowRight") seek(S.t + 1 / FPS);
});
function renderAll() { renderTimeline(); renderInspector(); dirty = true; }

/* ---------------- capabilities ---------------- */
const cap = {};
/* ---------------- standalone mode: when the online service isn't there, keep everything on this device ---------------- */
let LOCAL = false;
const localDb = (() => {
  const KEY = "reelcut-local-db";
  let mem = {};
  try { mem = JSON.parse(localStorage.getItem(KEY) || "{}") || {}; } catch (e) { mem = {}; }
  const subs = new Set();
  const clone = (o) => JSON.parse(JSON.stringify(o));
  let saveT; const save = () => { clearTimeout(saveT); saveT = setTimeout(() => { const txt = JSON.stringify(mem); try { localStorage.setItem(KEY, txt); } catch (e) { } if (window.webkit?.messageHandlers?.reelcutStore) { try { window.webkit.messageHandlers.reelcutStore.postMessage({ op: "put", id: "reelcut__db", type: "application/json", data: btoa(unescape(encodeURIComponent(txt))) }); } catch (e) { } } }, 80); };
  const notify = () => setTimeout(() => subs.forEach(f => f()), 0);
  const snapOf = (p) => ({ id: p.split("/").pop(), exists: !!mem[p], data: () => mem[p] ? clone(mem[p]) : undefined });
  const doc = (p) => ({
    id: p.split("/").pop(), path: p,
    get: async () => snapOf(p),
    set: async (d) => { mem[p] = clone(d); save(); notify(); },
    update: async (d) => { if (!mem[p]) throw { code: "not_found", message: "Not found" }; Object.assign(mem[p], clone(d)); save(); notify(); },
    delete: async () => { delete mem[p]; save(); notify(); },
    onSnapshot: (next) => { const f = () => next(snapOf(p)); subs.add(f); f(); return () => subs.delete(f); },
  });
  const coll = (cp, filt = [], ord = null, lim = Infinity) => {
    const depth = cp.split("/").length + 1;
    const q = {
      where: (f, op, v) => coll(cp, [...filt, [f, v]], ord, lim),
      orderBy: (f, dir) => coll(cp, filt, [f, dir], lim),
      limit: (n) => coll(cp, filt, ord, n),
      doc: (id) => doc(cp + "/" + (id || Math.random().toString(36).slice(2, 12))),
      add: async (d) => { const id = Date.now().toString(36) + Math.random().toString(36).slice(2, 8); mem[cp + "/" + id] = clone(d); save(); notify(); return doc(cp + "/" + id); },
      get: async () => {
        let docs = Object.keys(mem).filter(k => k.startsWith(cp + "/") && k.split("/").length === depth).map(snapOf).filter(s => filt.every(([f, v]) => s.data()[f] === v));
        if (ord) docs.sort((a, b) => ((a.data()[ord[0]] > b.data()[ord[0]]) - (a.data()[ord[0]] < b.data()[ord[0]])) * (ord[1] === "desc" ? -1 : 1));
        docs = docs.slice(0, lim); return { docs, empty: !docs.length, size: docs.length };
      },
      onSnapshot: (next) => { const f = () => q.get().then(next); subs.add(f); f(); return () => subs.delete(f); },
    };
    return q;
  };
  return { doc, collection: (p) => coll(p), dump: () => clone(mem), merge: (o, all) => { for (const k of Object.keys(o || {})) if (typeof k === "string" && k.split("/").length % 2 === 0 && (all || !k.startsWith("meta/"))) mem[k] = o[k]; save(); notify(); }, flush: () => { try { localStorage.setItem(KEY, JSON.stringify(mem)); } catch (e) { } } };
})();
/* Inside the native iPhone/iPad/Mac app (Xcode, WKWebView) the app's Swift code provides two helpers:
   reelcutStore keeps videos and data as real files, reelcutSave shows the Save/Share sheet. */
const NATIVE = !!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.reelcutStore);
const NATIVE_SAVE = !!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.reelcutSave);
const nativeStore = (msg) => { try { return Promise.resolve(window.webkit.messageHandlers.reelcutStore.postMessage(msg)); } catch (e) { return Promise.reject(e); } };
const b64ToBlob = (b64, type) => new Blob([Uint8Array.from(atob(b64), c => c.charCodeAt(0))], { type: type || "application/octet-stream" });
const blobToB64n = (b) => new Promise((res) => { const r = new FileReader(); r.onload = () => res(String(r.result).split(",")[1] || ""); r.onerror = () => res(""); r.readAsDataURL(b); });
const localBlobs = (() => {
  const memBlobs = new Map(); let dbp = null;
  if (NATIVE) return {
    put: async (id, blob) => { memBlobs.set(id, blob); await nativeStore({ op: "put", id, type: blob.type, data: await blobToB64n(blob) }).catch(() => { }); },
    get: async (id) => { if (memBlobs.has(id)) return memBlobs.get(id); const r = await nativeStore({ op: "get", id }).catch(() => null); if (!r || typeof r.data !== "string") return null; const b = b64ToBlob(r.data, r.type); memBlobs.set(id, b); return b; },
    del: async (id) => { memBlobs.delete(id); await nativeStore({ op: "del", id }).catch(() => { }); },
  };
  const open = () => dbp || (dbp = new Promise((res) => {
    try { const r = indexedDB.open("reelcut-media", 1); r.onupgradeneeded = () => r.result.createObjectStore("blobs"); r.onsuccess = () => res(r.result); r.onerror = () => res(null); }
    catch (e) { res(null); }
  }));
  const tx = async (mode, fn) => { const db = await open(); if (!db) return null; return new Promise((res) => { try { const t = db.transaction("blobs", mode); const r = fn(t.objectStore("blobs")); t.oncomplete = () => res(r?.result ?? true); t.onerror = () => res(null); } catch (e) { res(null); } }); };
  return {
    // Saved as raw bytes + type (iPhone Safari and home-screen web apps store this more reliably than Blob objects).
    put: async (id, blob) => { memBlobs.set(id, blob); const buf = await blob.arrayBuffer(); await tx("readwrite", s => s.put({ type: blob.type, buf }, id)); },
    get: async (id) => {
      if (memBlobs.has(id)) return memBlobs.get(id);
      const v = await tx("readonly", s => s.get(id)); if (!v) return null;
      const b = v instanceof Blob ? v : (v.buf ? new Blob([v.buf], { type: v.type || "application/octet-stream" }) : null);
      if (b) memBlobs.set(id, b); return b;
    },
    del: async (id) => { memBlobs.delete(id); await tx("readwrite", s => s.delete(id)); },
  };
})();
const urlCache = new Map();
async function mediaUrl(id) {
  if (SUPA) return supaUrl(id);
  if (!LOCAL) return "/_blob/" + id;
  if (urlCache.has(id)) return urlCache.get(id);
  const b = await localBlobs.get(id); if (!b) return null;
  const u = URL.createObjectURL(b); urlCache.set(id, u); return u;
}
function setMedia(el, id, attr = "src", suffix = "") {
  if (SUPA) { el[attr] = supaUrl(id) + suffix; return; }
  if (!LOCAL) { el[attr] = "/_blob/" + id + suffix; return; }
  mediaUrl(id).then(u => { if (u) el[attr] = u + suffix; else if (attr === "src" && el.tagName === "IMG") el.remove(); });
}
const localUid = () => { let u = null; try { u = localStorage.getItem("reelcut-local-uid") || (localDb.dump()["meta/device"] || {}).uid; if (u) localStorage.setItem("reelcut-local-uid", u); if (!u) { u = "u_" + crypto.getRandomValues(new Uint32Array(4)).join("").slice(0, 22); localStorage.setItem("reelcut-local-uid", u); localDb.doc("meta/device").set({ uid: u }); } } catch (e) { u = u || "u_device"; } return u; };
const localCaps = {
  db: localDb,
  user: { id: async () => localUid(), isOwner: async () => false, canEdit: async () => true },
  assets: {
    upload: async (blob) => { const id = "l" + Date.now().toString(36) + Math.random().toString(36).slice(2, 8); await localBlobs.put(id, blob); return { id, url: "", sizeBytes: blob.size, contentType: blob.type }; },
    list: async () => ({ assets: [], usage: { files: 0, bytes: 0, maxFiles: 0, maxBytes: 0 } }),
    delete: async (id) => { await localBlobs.del(id); return { deleted: true }; },
  },
  downloads: {
    save: async ({ filename, data }) => {
      if (NATIVE_SAVE) { const blob = data instanceof Blob ? data : new Blob([data]); window.webkit.messageHandlers.reelcutSave.postMessage({ filename, mime: blob.type, data: await blobToB64n(blob) }); return { status: "delivered" }; }
      const u = URL.createObjectURL(data instanceof Blob ? data : new Blob([data]));
      const a = document.createElement("a"); a.href = u; a.download = filename; document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(u), 60000); return { status: "saved" };
    },
  },
};
/* ---------------- ONLINE SHARING (Supabase) ----------------
   Paste your project's two values here (Supabase > Project Settings > API). The "anon public" key is meant to be
   public (like an address); your data is protected by the security rules in reelcut-setup.sql.
   Leave them empty and Reelcut keeps everything on the device instead. */
const REELCUT_ONLINE = {
  url: "",      // like "https://abcdefghijkl.supabase.co"
  anonKey: "",  // the long "anon public" key
};
let SUPA = false, sb = null;
const SUPA_LIB = "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.45.4/dist/umd/supabase.js";
// Values typed into the Connect box on this device (used until they're built into the file).
try { const o = JSON.parse(localStorage.getItem("reelcut-online") || "null"); if (o && !REELCUT_ONLINE.url && typeof o.url === "string" && typeof o.anonKey === "string") { REELCUT_ONLINE.url = o.url; REELCUT_ONLINE.anonKey = o.anonKey; } } catch (e) { }
const onlineConfigured = () => /^https:\/\/[a-z0-9-]+\.supabase\.(co|in)\/?$/i.test(REELCUT_ONLINE.url || "") && (REELCUT_ONLINE.anonKey || "").length > 40;
function loadSupabase() {
  return new Promise((res) => {
    if (window.supabase?.createClient) return res(true);
    const s = document.createElement("script"); s.src = SUPA_LIB; s.async = true;
    const t = setTimeout(() => res(false), 9000);
    s.onload = () => { clearTimeout(t); res(!!window.supabase?.createClient); };
    s.onerror = () => { clearTimeout(t); res(false); };
    document.head.appendChild(s);
  });
}
/* A small document store on one table ("docs"): every record has a path like "videos/abc" and a JSON body,
   so the rest of the app works the same online, in the shared link and on the device. */
const supaDb = (() => {
  const queries = new Set(); let chan = null, pollT = null;
  const clone = (o) => JSON.parse(JSON.stringify(o));
  const snapOf = (path, data) => ({ id: path.split("/").pop(), exists: !!data, data: () => data ? clone(data) : undefined });
  const fail = (error) => { const e = new Error(error?.message || "Online request failed"); e.code = error?.code; throw e; };
  const colOf = (p) => p.split("/").slice(0, -1).join("/");
  function refresh(col) { for (const q of queries) if (!col || q.col === col) q.run(); }
  let rT = null, pending = new Set(), all = false;
  function refreshSoon(col) { if (col) pending.add(col); else all = true; clearTimeout(rT); rT = setTimeout(() => { const cols = [...pending]; pending.clear(); if (all) { all = false; refresh(); } else cols.forEach(refresh); }, 120); }
  function startLive() {
    if (chan || !sb) return;
    try {
      chan = sb.channel("reelcut-docs").on("postgres_changes", { event: "*", schema: "public", table: "docs" }, (pl) => refreshSoon(pl?.new?.col || pl?.old?.col || null)).subscribe();
    } catch (e) { }
    pollT = setInterval(() => refreshSoon(null), 25000); // safety net if live updates drop
  }
  async function fetchCol(col, filt, lim) {
    const out = []; const page = 1000;
    for (let from = 0; out.length < lim; from += page) {
      let q = sb.from("docs").select("path,data").eq("col", col);
      for (const [f, v] of filt) q = q.eq("data->>" + f, String(v));
      const { data, error } = await q.order("path").range(from, from + page - 1);
      if (error) fail(error);
      out.push(...(data || []));
      if (!data || data.length < page) break;
    }
    return out;
  }
  const doc = (p) => {
    const col = colOf(p);
    const d = {
      id: p.split("/").pop(), path: p,
      get: async () => { const { data, error } = await sb.from("docs").select("data").eq("path", p).maybeSingle(); if (error) fail(error); return snapOf(p, data ? data.data : null); },
      set: async (body) => { const { error } = await sb.from("docs").upsert({ path: p, col, data: clone(body), updated_at: new Date().toISOString() }, { onConflict: "path" }); if (error) fail(error); refreshSoon(col); },
      update: async (body) => { const cur = await d.get(); if (!cur.exists) fail({ message: "Not found" }); await d.set({ ...cur.data(), ...clone(body) }); },
      delete: async () => { const { error } = await sb.from("docs").delete().eq("path", p); if (error) fail(error); refreshSoon(col); },
      onSnapshot: (next, onErr) => {
        const q = { col, run: async () => { try { next(await d.get()); } catch (e) { onErr && onErr(e); } } };
        queries.add(q); startLive(); q.run(); return () => queries.delete(q);
      },
    };
    return d;
  };
  const coll = (col, filt = [], ord = null, lim = Infinity) => {
    const q = {
      where: (f, op, v) => coll(col, [...filt, [f, v]], ord, lim),
      orderBy: (f, dir) => coll(col, filt, [f, dir], lim),
      limit: (n) => coll(col, filt, ord, n),
      doc: (id) => doc(col + "/" + (id || (Date.now().toString(36) + Math.random().toString(36).slice(2, 10)))),
      add: async (body) => { const r = doc(col + "/" + Date.now().toString(36) + Math.random().toString(36).slice(2, 8)); await r.set(body); return r; },
      get: async () => {
        let rows = (await fetchCol(col, filt, lim === Infinity ? 100000 : Math.max(lim, 1000))).map(r => snapOf(r.path, r.data));
        if (ord) rows.sort((a, b) => { const x = a.data()[ord[0]], y = b.data()[ord[0]]; return ((x > y) - (x < y)) * (ord[1] === "desc" ? -1 : 1); });
        rows = rows.slice(0, lim);
        return { docs: rows, empty: !rows.length, size: rows.length };
      },
      onSnapshot: (next, onErr) => {
        const h = { col, run: async () => { try { next(await q.get()); } catch (e) { onErr && onErr(e); } } };
        queries.add(h); startLive(); h.run(); return () => queries.delete(h);
      },
    };
    return q;
  };
  return { doc, collection: (p) => coll(p), stop: () => { try { chan && sb.removeChannel(chan); } catch (e) { } chan = null; clearInterval(pollT); queries.clear(); } };
})();
const supaCaps = {
  db: supaDb,
  user: { id: async () => D.myId, isOwner: async () => false },
  assets: {
    upload: async (blob) => {
      const id = D.myId + "__" + Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
      const { error } = await sb.storage.from("media").upload(D.myId + "/" + id, blob, { contentType: blob.type || "application/octet-stream", upsert: false });
      if (error) { const e = new Error(error.message); e.code = /size|large/i.test(error.message) ? "too_large" : "upload_failed"; throw e; }
      return { id, url: supaUrl(id), sizeBytes: blob.size, contentType: blob.type };
    },
    list: async () => ({ assets: [], usage: { files: 0, bytes: 0, maxFiles: 0, maxBytes: 0 } }),
    delete: async (id) => { await sb.storage.from("media").remove([id.split("__")[0] + "/" + id]); return { deleted: true }; },
  },
  downloads: null, // set below to the same saver the on-device mode uses
};
const supaUrl = (id) => REELCUT_ONLINE.url.replace(/\/$/, "") + "/storage/v1/object/public/media/" + encodeURIComponent(id.split("__")[0]) + "/" + encodeURIComponent(id);
async function supaAuth(email, pw, creating) {
  if (creating) {
    const { data, error } = await sb.auth.signUp({ email, password: pw });
    if (error && !/registered|exists/i.test(error.message)) return { error: error.message.includes("Password") ? "Choose a stronger password (at least 8 characters)." : "Couldn't create your account: " + error.message };
    if (!error && data?.session) { D.myId = data.session.user.id; return {}; }
    if (!error && !data?.session) return { error: "We sent you an email. Tap the link in it to confirm your address, then come back and sign in." };
  }
  const { data, error } = await sb.auth.signInWithPassword({ email, password: pw });
  if (error) return { error: creating ? "An account with this email already exists. Sign in instead." : /confirm/i.test(error.message) ? "Confirm your email first: tap the link we sent you, then sign in." : "That email or password is incorrect." };
  D.myId = data.user.id; return {};
}
supaCaps.downloads = localCaps.downloads;
function use(name) {
  if (SUPA) return Promise.resolve(supaCaps[name] || null);
  if (LOCAL) return Promise.resolve(localCaps[name] || null);
  if (!cap[name]) cap[name] = (window.claude && window.claude.use)
    ? Promise.race([window.claude.use(name).catch(() => null), new Promise(r => setTimeout(() => r(null), 4000))])
    : Promise.resolve(null);
  return cap[name];
}

/* ---------------- export ---------------- */
const modal = $("#modal");
const SEG_LEN = 40;          // seconds per published part (keeps each upload under 20 MB)
const SEG_BPS = 2800000;     // video bitrate for published parts
const FULL_BPS = 5000000;    // video bitrate for the single file you save
function pickMime() {
  const opts = ["video/mp4;codecs=avc1.42E01E,mp4a.40.2", "video/mp4", "video/webm;codecs=vp9,opus", "video/webm;codecs=vp8,opus", "video/webm"];
  for (const o of opts) if (window.MediaRecorder && MediaRecorder.isTypeSupported(o)) return o;
  return "";
}
let lastExport = null;
async function exportVideo() {
  const dur = projectDur();
  if (!dur) return toast("Add a clip before exporting");
  if (!window.MediaRecorder || !cv.captureStream) return toast("This browser can't record video. Try Chrome, Edge, Firefox or Safari 14.1+.");
  pause(); ensureAudio(); unlockAll(); closeSheet();
  const mime = pickMime();
  const stream = cv.captureStream(FPS);
  if (recDest) for (const tr of recDest.stream.getAudioTracks()) stream.addTrack(tr);
  const mk = (bps) => new MediaRecorder(stream, mime ? { mimeType: mime, videoBitsPerSecond: bps, audioBitsPerSecond: 128000 } : { videoBitsPerSecond: bps });
  const record = (bps, startT) => {
    const r = mk(bps), chunks = [];
    r.ondataavailable = (ev) => ev.data && ev.data.size && chunks.push(ev.data);
    const done = new Promise(res => { r.onstop = () => res(chunks); });
    r.start(1000);
    return { r, chunks, done, start: startT, end: null };
  };
  let wake = null;
  try { wake = await navigator.wakeLock?.request("screen"); } catch (e) { }
  let cancelled = false, poster = null, full, seg;
  const segs = [];
  modal.className = "modal"; modal.onclick = null; modal.hidden = false;
  modal.innerHTML = `<div class="card"><h2>Exporting your video</h2><p>Recording ${fmtShort(dur)} in real time at ${S.W}×${S.H}, so this takes as long as the video. Keep this tab open and on screen.</p><div class="bar"><i id="exBar"></i></div><div class="rec" id="exTc">00:00:00</div><div class="row-btns"><button class="btn" id="exCancel">Cancel</button></div></div>`;
  const stopAll = () => { try { full.r.stop(); } catch (e) { } try { seg.r.stop(); } catch (e) { } };
  $("#exCancel").onclick = () => { cancelled = true; onEnd = null; pause(); stopAll(); };
  S.exporting = true; S.sel = null; renderTimeline();
  seek(0); syncEls();
  await new Promise(r => setTimeout(r, 450)); // let first frames decode
  try { full = record(FULL_BPS, 0); seg = record(SEG_BPS, 0); }
  catch (e) { S.exporting = false; modal.hidden = true; wake?.release?.(); return toast("Recording failed to start: " + e.message); }
  const posterAt = Math.min(1, dur * 0.3);
  const frames = [], frameAts = [0.08, 0.25, 0.42, 0.58, 0.75, 0.92].map(f => f * dur);
  const prog = setInterval(() => {
    $("#exBar") && ($("#exBar").style.width = (S.t / dur * 100) + "%");
    $("#exTc") && ($("#exTc").textContent = fmt(S.t) + " / " + fmt(dur) + (segs.length ? `  ·  part ${segs.length + 1}` : ""));
    if (!poster && S.t >= posterAt) { poster = "pending"; cv.toBlob(b => poster = b, "image/jpeg", 0.82); }
    while (frameAts.length && S.t >= frameAts[0]) { frameAts.shift(); grabFrame(frames); }
    if (S.playing && S.t - seg.start >= SEG_LEN && dur - S.t > 2) { // roll over to a new part
      const old = seg; seg = record(SEG_BPS, S.t); old.end = S.t; old.r.stop(); segs.push(old);
    }
  }, 100);
  let finished = false;
  const finish = async () => {
    if (finished) return; finished = true;
    if (!full || !seg) { clearInterval(prog); S.exporting = false; wake?.release?.(); modal.hidden = true; return; }
    seg.end = Math.min(dur, S.t || dur); segs.push(seg);
    stopAll();
    const fullChunks = await full.done;
    const segChunks = await Promise.all(segs.map(s => s.done));
    clearInterval(prog); S.exporting = false; stream.getVideoTracks().forEach(t => t.stop()); wake?.release?.();
    if (cancelled) { modal.hidden = true; toast("Export cancelled"); return; }
    const type = (full.r.mimeType || mime || "video/webm").split(";")[0];
    const parts = segs.map((s, i) => ({ blob: new Blob(segChunks[i], { type }), dur: Math.max(0.1, (s.end ?? dur) - s.start) }));
    lastExport = { blob: new Blob(fullChunks, { type }), parts, poster: poster instanceof Blob ? poster : null, frames: frames.filter(f => f instanceof Blob), type, dur, w: S.W, h: S.H };
    showExportDone();
  };
  $("#exCancel").onclick = () => { cancelled = true; onEnd = null; pause(); finish(); };
  play(false);
  onEnd = () => setTimeout(finish, 150);
}
function grabFrame(list) {
  const c = document.createElement("canvas"), sc = 360 / Math.max(S.W, S.H);
  c.width = Math.round(S.W * sc); c.height = Math.round(S.H * sc);
  c.getContext("2d").drawImage(cv, 0, 0, c.width, c.height);
  const i = list.length; list.push(null); c.toBlob(b => { list[i] = b; }, "image/jpeg", 0.7);
}
/* Automatic rating: words in the title and on-screen text, plus an AI look at frames from the video when this
   copy of Reelcut can use it. Nobody picks their own rating. Reports from viewers can still raise it later. */
async function autoRate(ex, title, clipText) {
  const textR = Math.max(detectRating(title), detectRating(clipText));
  let rating = textR, block = false, reason = "", looked = false, aiTopics = [];
  try {
    const ai = await use("sample");
    const lim = ai && await ai.limits().catch(() => null);
    if (ai && lim?.images && ex.frames?.length) {
      const imgs = ex.frames.slice(0, Math.max(1, lim.images.maxCount || 4));
      const out = await ai.json(`You check videos for a video-sharing app that kids use. The images are ${imgs.length} frames taken in order from ONE user video.
Title: ${JSON.stringify(title || "")}
On-screen text: ${JSON.stringify(clipText || "")}
Rate the whole video for who may watch it:
0 = fine for all ages.
15 = mild: mild swear words, crude jokes, mild cartoon or slapstick violence, mildly scary things.
18 = mature: strong swear words, suggestive or sexual themes, realistic violence, blood, weapons used threateningly, drugs, alcohol or smoking shown positively, dangerous stunts kids could copy.
Set "block" to true only for content no one may post: nudity or sexual content, anything sexualizing a minor, gore, hate symbols or slurs, self-harm, or clearly illegal acts.
Also list up to 5 short lowercase topics the video is about (for example "skateboarding", "cooking", "cats", "gaming", "dance").
Reply with JSON only: {"rating": 0 or 15 or 18, "block": true or false, "reason": "one short, friendly sentence for the creator", "topics": ["..."]}`, { images: imgs, modelTier: "quick", cache: false });
      const r = +out?.rating;
      if ([0, 15, 18].includes(r)) { rating = Math.max(rating, r); looked = true; }
      if (out?.block === true) { block = true; looked = true; }
      if (typeof out?.reason === "string") reason = out.reason.slice(0, 200);
      if (Array.isArray(out?.topics)) aiTopics = out.topics.filter(t => typeof t === "string").map(t => t.toLowerCase().replace(/[^a-z0-9 ]/g, "").trim().slice(0, 30)).filter(Boolean).slice(0, 5);
    }
  } catch (e) { /* the frame check is optional; the word check still applies */ }
  if (!reason) reason = textR === 18 ? "Your title or on-screen text has strong language." : textR === 15 ? "Your title or on-screen text has some swearing." : "Nothing in your title or on-screen text needs an age limit.";
  if (!looked) reason += " The picture check isn't available here, so this rating is based on words only. Viewers can still report it.";
  return { rating, block, reason, topics: [...new Set([...aiTopics, ...keywords(title + " " + clipText)])].slice(0, 10) };
}
function showExportDone() {
  const ex = lastExport; const url = URL.createObjectURL(ex.blob);
  const ext = ex.type.includes("mp4") ? "mp4" : "webm";
  const mb = (ex.blob.size / 1048576).toFixed(1);
  const pubMb = (ex.parts.reduce((a, p) => a + p.blob.size, 0) / 1048576).toFixed(1);
  modal.className = "modal"; modal.onclick = null; modal.hidden = false;
  modal.innerHTML = `<div class="card exp-card">
    <h2>Your video is ready</h2>
    <video controls playsinline src="${url}"></video>
    <p>${ex.w}×${ex.h} · ${fmtShort(ex.dur)} · ${mb} MB · ${ext.toUpperCase()}</p>
    <div id="expChoose" style="display:flex;flex-direction:column;gap:12px">
      <b style="font-size:17px">What do you want to do with it?</b>
      <div class="choice">
        <button class="opt" id="optSave"><span class="oi"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3v12M7 10l5 5 5-5M5 19h14"/></svg></span><span class="ot"><b>Save to my device</b><span>Download the finished video file to this phone or computer. Nothing gets posted, so only you have it.</span></span><span class="go" id="optSaveGo">Save video</span></button>
        <button class="opt pub" id="optPub"><span class="oi"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c2.5 2.6 3.8 5.6 3.8 9s-1.3 6.4-3.8 9c-2.5-2.6-3.8-5.6-3.8-9S9.5 5.6 12 3z"/></svg></span><span class="ot"><b>Publish on Reelcut</b><span>Share it so people on Reelcut can watch it. Next you'll pick Video or Scroll, add a title and choose who can watch.</span></span><span class="go">Set up my post</span></button>
      </div>
      <p style="font-size:14px">You can do both: save it to your device first, then publish it.</p>
      <button class="btn ghost" id="expClose">Close</button>
    </div>
    <div class="ask" id="askBox" hidden>
      <button type="button" class="linkbtn" id="pubBack">← Back to the two choices</button>
      <b>Publish on Reelcut</b>
      <p>Publishing makes it public so everyone on Reelcut can watch it.${ex.parts.length > 1 ? ` It uploads in ${ex.parts.length} parts (${pubMb} MB) that play back to back as one video.` : ""}</p>
      <div style="font-size:14px;font-weight:600">Post it as</div>
      <div class="kind" role="radiogroup" aria-label="Post it as">
        <button type="button" role="radio" data-k="scroll"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round"><rect x="6" y="2.5" width="12" height="19" rx="2.5"/><path d="m10.5 9.5 4 2.5-4 2.5z" fill="currentColor"/></svg><b>Scroll</b><span>Short vertical video in the swipe-through Scrolls feed</span></button>
        <button type="button" role="radio" data-k="video"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round"><rect x="2.5" y="5" width="19" height="14" rx="2.5"/><path d="m10 9 5 3-5 3z" fill="currentColor"/></svg><b>Video</b><span>Regular video with its own player on Home</span></button>
      </div>
      <input id="pubTitle" maxlength="120" placeholder="Add a title (optional)" aria-label="Title">
      <div class="check" id="autoCheck"><span class="ci"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3 4.5 6v5.5c0 4.5 3.2 8.2 7.5 9.5 4.3-1.3 7.5-5 7.5-9.5V6z"/><path d="m8.8 12 2.2 2.2 4.4-4.4"/></svg></span><div><b id="chkHead">Automatic content check</b><span id="chkText">When you tap Publish, Reelcut checks your title, on-screen text and what's in the video, then decides who can watch it: All ages, 15+ or 18+.</span></div></div>
      <div class="row-btns"><button class="btn ghost" id="noPub">Cancel</button><button class="btn primary" id="yesPub">Publish now</button></div>
      <div class="err" id="pubErr" hidden></div>
    </div>
  </div>`;
  const showPub = (on) => { $("#expChoose").hidden = on; $("#askBox").hidden = !on; if (on) focusSoon(() => $("#pubTitle")); };
  $("#optPub").onclick = () => showPub(true);
  $("#pubBack").onclick = () => showPub(false);
  $("#noPub").onclick = () => showPub(false);
  $("#expClose").onclick = () => { modal.hidden = true; URL.revokeObjectURL(url); };
  $("#optSave").onclick = async () => {
    const dl = await use("downloads");
    if (!dl) return toast("Saving isn't available in this view. Use the video's menu (⋮) to save it instead.", 4000);
    try { await dl.save({ filename: `reelcut-${Date.now()}.${ext}`, data: ex.blob }); toast("Saved to your device"); $("#optSave").classList.add("done"); $("#optSaveGo").textContent = "Saved ✓"; }
    catch (e) { toast(e?.code === "declined" ? "Save cancelled" : e?.code === "too_large" ? "This video is too large to save from here. Try a shorter export." : "Couldn't save: " + (e?.message || "unknown error"), 4000); }
  };
  let kind = ex.h > ex.w && ex.dur <= 180 ? "scroll" : "video";
  const kbtns = modal.querySelectorAll(".kind button");
  const kui = () => kbtns.forEach(b => b.setAttribute("aria-checked", String(b.dataset.k === kind)));
  kbtns.forEach(b => b.onclick = () => { kind = b.dataset.k; kui(); }); kui();
  const clipText = S.clips.map(c => c.text?.content || "").join(" ");
  $("#yesPub").onclick = async () => {
    const title = $("#pubTitle").value.trim(), btn = $("#yesPub"), err = $("#pubErr");
    err.hidden = true; btn.disabled = true; btn.textContent = "Checking your video…";
    $("#chkHead").textContent = "Checking…"; $("#chkText").textContent = "Looking at your title, on-screen text and video frames.";
    const res = await autoRate(ex, title, clipText);
    const lim = viewerMax();
    $("#autoCheck").className = "check r" + res.rating + (res.block ? " bad" : "");
    $("#chkHead").textContent = res.block ? "This can't be posted" : `Rated ${RATE_LABEL[res.rating]}`;
    $("#chkText").textContent = res.reason;
    const stop = (m) => { err.textContent = m; err.hidden = false; btn.disabled = false; btn.textContent = "Publish now"; };
    if (res.block) return stop("Reelcut doesn't allow this kind of content. Edit the video and export it again.");
    if (res.rating > lim) return stop(`This is rated ${RATE_LABEL[res.rating]}, and you need to be ${res.rating} or older to post it. Edit it and try again.`);
    publish(ex, title, kind, res.rating, res.rating, res.topics);
  };
}
async function publish(ex, title, kind, rating = 0, autoRating = 0, topics = []) {
  const err = $("#pubErr"); const btn = $("#yesPub");
  const fail = (m) => { err.hidden = false; err.textContent = m; btn.disabled = false; btn.textContent = "Try again"; };
  err.hidden = true; btn.disabled = true; btn.textContent = "Checking space…";
  const big = ex.parts.find(p => p.blob.size > MAX_UPLOAD);
  if (big) return fail(`One part came out at ${(big.blob.size / 1048576).toFixed(1)} MB, over the 20 MB limit per part. Export again; very busy footage can need a second try.`);
  const [assets, db, user] = await Promise.all([use("assets"), use("db"), use("user")]);
  if (!assets || !db) return fail("Publishing isn't available right now. You can still save the video to your device.");
  const total = ex.parts.reduce((a, p) => a + p.blob.size, 0) + (ex.poster?.size || 0);
  try {
    const { usage } = await assets.list();
    if (usage && usage.maxBytes && usage.bytes + total > usage.maxBytes) {
      const free = Math.max(0, usage.maxBytes - usage.bytes) / 1048576;
      return fail(`Scrolls has ${free.toFixed(0)} MB of space left and this video needs ${(total / 1048576).toFixed(0)} MB. Delete older videos or export a shorter one.`);
    }
    if (usage && usage.maxFiles && usage.files + ex.parts.length + 1 > usage.maxFiles) return fail("Scrolls has reached its file limit. Delete older videos to make room.");
  } catch (e) { /* listing is optional; uploads will report quota problems */ }
  const uploaded = [];
  try {
    for (let i = 0; i < ex.parts.length; i++) {
      btn.textContent = ex.parts.length > 1 ? `Uploading part ${i + 1} of ${ex.parts.length}…` : "Publishing…";
      uploaded.push((await assets.upload(ex.parts[i].blob, { type: ex.type })).id);
    }
    let posterId = null;
    if (ex.poster) { try { posterId = (await assets.upload(ex.poster, { type: "image/jpeg" })).id; } catch (e) { } }
    const authorId = (await user?.id?.()) || null;
    await db.collection("videos").add({
      title: title.slice(0, 120), kind: kind === "video" ? "video" : "scroll", rating: [0, 15, 18].includes(rating) ? rating : 0, autoRating, topics: Array.isArray(topics) ? topics.slice(0, 10) : [], videoId: uploaded[0], parts: uploaded,
      partDurs: ex.parts.map(p => Math.round(p.dur * 10) / 10), posterId, authorId,
      createdAt: Date.now(), w: ex.w, h: ex.h, duration: Math.round(ex.dur * 10) / 10,
    });
    modal.hidden = true; toast(kind === "video" ? "Published! Your video is on Home." : "Published! It's now on Scrolls."); showTab("mine", { force: true });
  } catch (e) {
    for (const id of uploaded) assets.delete(id).catch(() => { });
    const code = e?.code;
    fail(code === "not_granted" || code === "not_uploader" ? "Your account can't post videos right now. Try again later." :
      code === "too_large" ? "A part is too large. Export again." :
      code === "quota_or_state" ? "Scrolls storage is full right now. Delete older videos or export a shorter one." :
      code === "rate_limited" ? "Too many uploads at once. Wait a minute and tap Try again." :
      "Publishing failed: " + (e?.message || "unknown error"));
  }
}
$("#exportBtn").onclick = exportVideo;

/* ---------------- shared data ---------------- */
const D = { db: null, user: null, myId: null, me: null, account: null, isOwner: false, videos: [], allVideos: [], reports: new Map(), trust: [], lib: { folders: [] }, profiles: {}, likes: new Map(), follows: [], views: new Map(), myViews: new Set(), comments: new Map(), loaded: false };
const SAFE_ID = /^[A-Za-z0-9_-]+$/;
const AV_COLORS = ["#ffb547", "#5ec8f2", "#19c37d", "#ff7a9c", "#b18cff", "#ff8a4d"];
const SV = (p, extra = "") => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" ${extra}>${p}</svg>`;
const IC = {
  heart: SV('<path d="M12 20s-7.5-4.6-9.2-9.3C1.6 7.3 3.9 4 7.3 4c2 0 3.6 1.1 4.7 2.7C13.1 5.1 14.7 4 16.7 4c3.4 0 5.7 3.3 4.5 6.7C19.5 15.4 12 20 12 20z"/>'),
  heartFill: '<svg viewBox="0 0 24 24"><path d="M12 20s-7.5-4.6-9.2-9.3C1.6 7.3 3.9 4 7.3 4c2 0 3.6 1.1 4.7 2.7C13.1 5.1 14.7 4 16.7 4c3.4 0 5.7 3.3 4.5 6.7C19.5 15.4 12 20 12 20z"/></svg>',
  comment: SV('<path d="M21 12a8.5 8.5 0 0 1-12.4 7.6L3 21l1.5-5.2A8.5 8.5 0 1 1 21 12z"/>'),
  share: SV('<path d="M4 12v7a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-7M16 6l-4-4-4 4M12 2v14"/>'),
  search: SV('<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>'),
  video: SV('<rect x="2.5" y="5" width="19" height="14" rx="2.5"/><path d="m10 9 5 3-5 3z" fill="currentColor"/>'),
  scroll: SV('<rect x="6" y="2.5" width="12" height="19" rx="2.5"/><path d="m10.5 9.5 4 2.5-4 2.5z" fill="currentColor"/>'),
  people: SV('<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c.7-3.6 3.3-5.5 6.5-5.5s5.8 1.9 6.5 5.5"/><circle cx="17" cy="9" r="2.5"/><path d="M17 14.5c2.4 0 4 1.5 4.5 4"/>'),
  flame: SV('<path d="M12 21c-4 0-7-2.7-7-6.6 0-3.3 2.4-5.3 3.6-7.9.4 1.8 1.4 3 2.6 3.6C11 6.6 12.6 4 15 3c-.5 3 1.2 4.6 2.5 6.4 1 1.4 1.5 3 1.5 4.6C19 18.3 16 21 12 21z"/>'),
  spark: SV('<path d="M12 3v4M12 17v4M3 12h4M17 12h4M6 6l2.5 2.5M15.5 15.5 18 18M6 18l2.5-2.5M15.5 8.5 18 6"/>'),
  play: SV('<path d="M7 4.5v15l13-7.5z" fill="currentColor"/>'),
  edit: SV('<path d="M4 20h4L19 9a2.8 2.8 0 0 0-4-4L4 16z"/>'),
  phone: SV('<path d="M5 3h3l2 5-2.5 1.5a11 11 0 0 0 5 5L14 12l5 2v3a2 2 0 0 1-2 2A16 16 0 0 1 3 5a2 2 0 0 1 2-2z"/>'),
  cam: SV('<rect x="2.5" y="6" width="13" height="12" rx="2.5"/><path d="m15.5 10.5 6-3.5v10l-6-3.5"/>'),
  more: SV('<circle cx="5" cy="12" r="1.6" fill="currentColor"/><circle cx="12" cy="12" r="1.6" fill="currentColor"/><circle cx="19" cy="12" r="1.6" fill="currentColor"/>'),
  save: SV('<path d="M3 6.5A2.5 2.5 0 0 1 5.5 4h4l2 2.5h7A2.5 2.5 0 0 1 21 9v8.5a2.5 2.5 0 0 1-2.5 2.5h-13A2.5 2.5 0 0 1 3 17.5z"/><path d="M12 10v6M9 13h6"/>'),
  flag: SV('<path d="M5 21V4h11l-1.5 4L16 12H5"/>'),
  eye: SV('<path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>'),
};
const hist = (() => { try { return JSON.parse(localStorage.getItem("reelcut-hist") || "{}"); } catch (e) { return {}; } })();
hist.seen = hist.seen || {}; hist.authors = hist.authors || {};
function saveHist() { try { localStorage.setItem("reelcut-hist", JSON.stringify(hist)); } catch (e) { } }
function markWatched(v) {
  learn(v, 1, "done");
  if (D.db && D.myId && !D.myViews.has(v.id)) { D.myViews.add(v.id); D.db.doc("views/" + v.id + "_" + D.myId).set({ videoId: v.id, userId: D.myId, at: Date.now() }).catch(() => { }); }
  if (hist.seen[v.id]) return; hist.seen[v.id] = Date.now();
  if (v.authorId && v.authorId !== D.myId) hist.authors[v.authorId] = (hist.authors[v.authorId] || 0) + 1;
  saveHist();
}
const prof = (uid) => D.profiles[uid] || null;
const pname = (uid) => prof(uid)?.name || "Someone";
const phandle = (uid) => prof(uid)?.handle ? "@" + prof(uid).handle : "";
function avatar(uid, size, override, link) {
  const p = override || prof(uid);
  const el = document.createElement("span"); el.className = "av";
  el.style.width = el.style.height = size + "px"; el.style.fontSize = Math.round(size * 0.44) + "px";
  el.style.background = p && AV_COLORS.includes(p.color) ? p.color : "#8b93a7";
  el.textContent = ((p?.name || "?").trim()[0] || "?");
  if (link && uid) { el.setAttribute("role", "link"); el.setAttribute("aria-label", "Open profile"); el.onclick = (e) => { e.stopPropagation(); openProfile(uid); }; }
  return el;
}
const likeSet = (vid) => D.likes.get(vid) || new Set();
const likeCount = (vid) => likeSet(vid).size;
const viewCount = (vid) => D.views.get(vid) || 0;
const commentsOf = (vid) => D.comments.get(vid) || [];
const followersOf = (uid) => D.follows.filter(f => f.to === uid).length;
const followingOf = (uid) => D.follows.filter(f => f.from === uid).length;
const isFollowing = (uid) => D.follows.some(f => f.from === D.myId && f.to === uid);
const isScroll = (v) => v.kind !== "video";
const myVideos = () => D.videos.filter(v => v.authorId && v.authorId === D.myId);
function fmtLen(s) { s = Math.round(+s || 0); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); }
function fmtN(n) { return n >= 1e6 ? (n / 1e6).toFixed(1).replace(/\.0$/, "") + "M" : n >= 1e3 ? (n / 1e3).toFixed(1).replace(/\.0$/, "") + "K" : String(n); }
const plural = (n, w) => `${fmtN(n)} ${w}${n === 1 ? "" : "s"}`;
function when(ts) {
  const s = (Date.now() - ts) / 1000;
  if (s < 60) return "just now"; if (s < 3600) return Math.floor(s / 60) + "m ago"; if (s < 86400) return Math.floor(s / 3600) + "h ago";
  if (s < 86400 * 7) return Math.floor(s / 86400) + "d ago";
  return new Date(ts).toLocaleDateString(undefined, { month: "short", day: "numeric" });
}
function partsOf(v) { return Array.isArray(v.parts) && v.parts.length && v.parts.every(x => typeof x === "string" && SAFE_ID.test(x)) ? v.parts : [v.videoId]; }
function partDurs(v) { const p = partsOf(v); return Array.isArray(v.partDurs) && v.partDurs.length === p.length ? v.partDurs.map(x => +x || 0) : p.map(() => (+v.duration || 0) / p.length); }
/* ---------------- recommendations ----------------
   Brand new viewers get a random mix. Every Scroll or video teaches the feed:
   watching most of it, liking, commenting, saving, sharing and following pull similar things (same creator,
   same topics) up; skipping pushes them down. About 1 in 5 picks is deliberately something different so new
   interests can form. Anything skipped twice, or a creator/topic skipped over and over, stops appearing in
   the feeds (it can still be found by searching or on the creator's profile). Learning stays on this device. */
hist.aff = hist.aff || {}; hist.skips = hist.skips || {}; hist.done = hist.done || {};
const SESSION_SEED = Math.floor(Math.random() * 1e9);
function hrand(str) { let h = (2166136261 ^ SESSION_SEED) >>> 0; for (let i = 0; i < str.length; i++) { h ^= str.charCodeAt(i); h = Math.imul(h, 16777619) >>> 0; } return (h % 100000) / 100000; }
const STOP = new Set("the and for with this that from your have just what when then them they were will about into over very really some more most here there cool video scroll part new my our you are was its it's".split(" "));
function keywords(text) { return [...new Set(deLeet(text).replace(/[^a-z0-9 ]/g, " ").split(/\s+/).filter(w => w.length >= 3 && !STOP.has(w) && detectRating(w) === 0))].slice(0, 12); }
function features(v) {
  const f = [];
  if (v.authorId) f.push(["a:" + v.authorId, 1]);
  f.push(["k:" + (isScroll(v) ? "s" : "v"), 0.3]);
  const tops = Array.isArray(v.topics) ? v.topics.filter(x => typeof x === "string").map(x => x.toLowerCase().slice(0, 30)) : [];
  for (const w of [...new Set([...tops, ...keywords(v.title || "")])].slice(0, 12)) f.push(["w:" + w, 0.7]);
  return f;
}
function trimHist() {
  const a = Object.entries(hist.aff); if (a.length > 500) { a.sort((x, y) => Math.abs(y[1]) - Math.abs(x[1])); hist.aff = Object.fromEntries(a.slice(0, 400)); }
  for (const k of ["skips", "done", "seen"]) { const e = Object.entries(hist[k] || {}); if (e.length > 1500) hist[k] = Object.fromEntries(e.slice(-1000)); }
}
function learn(v, amount, why) {
  if (!v || v.authorId === D.myId) return;
  for (const [f, w] of features(v)) hist.aff[f] = clamp((hist.aff[f] || 0) * 0.97 + amount * w, -12, 12);
  if (why === "skip") hist.skips[v.id] = (hist.skips[v.id] || 0) + 1;
  if (why === "done") { hist.done[v.id] = Date.now(); delete hist.skips[v.id]; }
  trimHist(); saveHist();
}
function affinity(v) {
  let s = 0, topic = 0, tn = 0;
  for (const [f, w] of features(v)) { const a = hist.aff[f] || 0; if (f.startsWith("w:")) { topic += a; tn++; } else s += a * w; }
  return s + (tn ? topic / Math.sqrt(tn) : 0);
}
const hasHistory = () => Object.keys(hist.aff).length > 0;
function unwanted(v) { if (v.authorId === D.myId) return false; return (hist.skips[v.id] || 0) >= 2 || affinity(v) <= -6; }
function recScore(v) {
  const ageH = Math.max(0, (Date.now() - (+v.createdAt || 0)) / 36e5);
  let s = affinity(v) + 2 / (1 + ageH / 24) + Math.log1p(likeCount(v.id)) * 0.6 + Math.log1p(viewCount(v.id)) * 0.3 + Math.log1p(commentsOf(v.id).length) * 0.4;
  if (isFollowing(v.authorId)) s += 3;
  if (hist.done[v.id]) s -= 4;
  if (hist.skips[v.id]) s -= 2 * hist.skips[v.id];
  if (v.authorId === D.myId) s -= 3;
  return s;
}
function recommend(list) {
  const pool = list.filter(v => !unwanted(v));
  if (!hasHistory()) return pool.sort((a, b) => hrand(a.id) - hrand(b.id)); // first time: random
  const scored = pool.map(v => ({ v, s: recScore(v) }));
  const max = Math.max(1, ...scored.map(x => x.s));
  for (const x of scored) if (hrand("x" + x.v.id) < 0.2) x.s = max * (0.55 + hrand("y" + x.v.id) * 0.55); // now and then, something different
  return scored.sort((a, b) => b.s - a.s).map(x => x.v);
}
function resetRecs() { hist.aff = {}; hist.skips = {}; hist.done = {}; saveHist(); feedOrder = null; rerenderAll(); toast("Your recommendations start fresh now"); }
const score = recScore;
function trend(v) { if (Date.now() - (+v.createdAt || 0) > 7 * 864e5) return 0; return likeCount(v.id) * 3 + viewCount(v.id) + commentsOf(v.id).length * 2; }
function trendingIds() { return new Set(D.videos.map(v => [v.id, trend(v)]).filter(x => x[1] >= 3).sort((a, b) => b[1] - a[1]).slice(0, 3).map(x => x[0])); }

/* ---------------- views + nav ---------------- */
const VIEWS = ["splash", "auth", "home", "edit", "scrolls", "mine", "watch", "profile", "chats", "chat", "library"];
const TITLES = { home: "Home", edit: "Create", scrolls: "Scrolls", mine: "Your videos", watch: "Watch", profile: "Profile", chats: "Chats", chat: "Chat", library: "Library", auth: "", splash: "" };
const NAV_OF = { mine: "library", chat: "chats" };
let current = "splash", backTo = "home", profileId = null, watchId = null, player = null, profFilter = "all";
function showTab(which, opts = {}) {
  if (which === "mine" && !myVideos().length && !opts.force) which = "home";
  const prev = current; if (["home", "scrolls", "mine", "edit", "chats", "library"].includes(prev)) backTo = prev;
  if (prev === "chat" && which !== "chat" && chatUnsub) { chatUnsub(); chatUnsub = null; chatWith = null; }
  current = which;
  for (const v of VIEWS) $("#" + v).hidden = v !== which;
  const inApp = !["splash", "auth"].includes(which);
  $("#nav").hidden = !inApp; document.querySelector("header").hidden = which === "splash";
  $("#meChip").hidden = !inApp; $("#exportBtn").hidden = which !== "edit"; $("#createWrap").classList.toggle("editing", which === "edit");
  $("#hBack").hidden = !(which === "watch" || which === "profile" || which === "chat" || which === "mine");
  $("#hTitle").textContent = which === "profile" ? (phandle(profileId) || "Profile") : TITLES[which];
  const navKey = (which === "watch" || which === "profile") ? (NAV_OF[backTo] || backTo) : (NAV_OF[which] || which);
  for (const b of document.querySelectorAll(".nb")) { b.removeAttribute("aria-current"); if (b.dataset.go === navKey) b.setAttribute("aria-current", "page"); }
  if (prev === "edit" && which !== "edit") pause();
  if (which === "edit") requestAnimationFrame(() => { fitCanvas(); renderTimeline(); });
  if (which !== "watch" && player) { player.pause(); player.judge(); }
  if (which === "home") renderHome();
  if (which === "mine") renderMine();
  if (which === "watch") renderWatch();
  if (which === "profile") renderProfilePage();
  if (which === "chats") renderChats();
  if (which === "library") renderLibrary();
  if (which === "scrolls") { if (!scrollsJump && prev !== "scrolls") { for (const n of reelNodes.values()) judgeReel(n); feedOrder = null; feed.scrollTop = 0; } scrollsJump = false; renderFeed(); setTimeout(() => { for (const n of reelNodes.values()) { io.unobserve(n); io.observe(n); } }, 50); }
  else for (const n of reelNodes.values()) { n._pauseAll(); judgeReel(n); }
}
for (const b of document.querySelectorAll(".nb")) b.onclick = () => showTab(b.dataset.go);
$("#hBack").onclick = () => showTab(current === "chat" ? "chats" : current === "mine" ? "library" : backTo);
$("#startAdd").onclick = () => $("#fVideo").click();
function updateChrome() {
  if (current === "mine" && !myVideos().length) showTab("home");
  const chip = $("#meChip"); chip.innerHTML = "";
  if (D.me) { chip.appendChild(avatar(D.myId, 34, D.me)); const s = document.createElement("span"); s.textContent = "@" + D.me.handle; chip.appendChild(s); }
}
/* light / dark switch */
const rootEl = document.documentElement;
function setMode(m) { rootEl.setAttribute("data-mode", m); $("#modeBtn").setAttribute("aria-checked", String(m === "dark")); try { localStorage.setItem("reelcut-mode", m); } catch (e) { } }
$("#modeBtn").onclick = () => setMode(rootEl.getAttribute("data-mode") === "light" ? "dark" : "light");
$("#modeBtn").setAttribute("aria-checked", String(rootEl.getAttribute("data-mode") !== "light"));

/* ---------------- video cards ---------------- */
function openVideo(v) { isScroll(v) ? openScrollsAt(v.id) : openWatch(v.id); }
function videoCard(v, opts = {}) {
  const wide = !isScroll(v);
  const b = document.createElement("div"); b.className = "vcard" + (wide ? " w" : ""); b.setAttribute("role", "button"); b.tabIndex = 0;
  const th = document.createElement("div"); th.className = "thumb" + (wide ? " wide" : "");
  if (typeof v.posterId === "string" && SAFE_ID.test(v.posterId)) { const img = document.createElement("img"); img.alt = ""; img.loading = "lazy"; img.onerror = () => img.remove(); setMedia(img, v.posterId); th.appendChild(img); }
  else { const vv = document.createElement("video"); vv.muted = true; vv.preload = "metadata"; vv.playsInline = true; setMedia(vv, partsOf(v)[0], "src", "#t=0.5"); th.appendChild(vv); }
  const du = document.createElement("span"); du.className = "dur"; du.textContent = fmtLen(v.duration); th.appendChild(du);
  if (opts.trending?.has(v.id)) { const n = document.createElement("span"); n.className = "tag"; n.textContent = "TRENDING"; th.appendChild(n); }
  else if (!hist.seen[v.id] && v.authorId !== D.myId && Date.now() - v.createdAt < 864e5) { const n = document.createElement("span"); n.className = "tag new"; n.textContent = "NEW"; th.appendChild(n); }
  if (opts.mine) { const bg = document.createElement("span"); bg.className = "badge"; bg.textContent = isScroll(v) ? "SCROLL" : "VIDEO"; th.appendChild(bg); }
  // hover preview (mouse only)
  let hv = null;
  b.addEventListener("pointerenter", (e) => {
    if (e.pointerType !== "mouse" || hv) return;
    hv = document.createElement("video"); hv.className = "hov"; hv.muted = true; hv.loop = true; hv.playsInline = true;
    hv.addEventListener("playing", () => hv && hv.classList.add("on"));
    setMedia(hv, partsOf(v)[0]); th.insertBefore(hv, du); hv.play().catch(() => { });
  });
  b.addEventListener("pointerleave", () => { if (hv) { hv.pause(); hv.remove(); hv = null; } });
  const info = document.createElement("div"); info.className = "cinfo";
  const txt = document.createElement("div");
  const ct = document.createElement("div"); ct.className = "ct"; ct.textContent = (typeof v.title === "string" && v.title) || "Untitled";
  const cm = document.createElement("div"); cm.className = "cm";
  if (!opts.mine) { const w = document.createElement("span"); w.className = "who"; w.textContent = phandle(v.authorId) || pname(v.authorId); w.onclick = (e) => { e.stopPropagation(); openProfile(v.authorId); }; cm.append(w, " · "); }
  const er = effRating(v); if (er) { const rt = document.createElement("span"); rt.className = "rate r" + er; rt.textContent = RATE_LABEL[er]; cm.prepend(rt); }
  const vc = viewCount(v.id), lc = likeCount(v.id);
  cm.append([vc ? plural(vc, "view") : "", when(+v.createdAt || 0), lc ? `♥ ${fmtN(lc)}` : ""].filter(Boolean).join(" · "));
  txt.append(ct, cm);
  if (!opts.mine) info.appendChild(avatar(v.authorId, 34, null, true));
  info.appendChild(txt);
  b.append(th, info);
  b.onclick = () => openVideo(v); b.onkeydown = (e) => { if (e.key === "Enter") openVideo(v); };
  if (opts.folder) {
    const rm = document.createElement("button"); rm.className = "vdel"; rm.setAttribute("aria-label", "Remove from folder"); rm.innerHTML = SV('<path d="M6 6l12 12M18 6 6 18"/>');
    rm.onclick = (e) => { e.stopPropagation(); toggleInFolder(opts.folder, v.id); toast("Removed from folder"); };
    th.appendChild(rm);
  }
  if (opts.mine) {
    const del = document.createElement("button"); del.className = "vdel"; del.setAttribute("aria-label", "Delete video"); del.innerHTML = ICON.del;
    del.onclick = (e) => { e.stopPropagation(); deleteVideo(v, del); };
    th.appendChild(del);
  }
  return b;
}
let delArm = { id: null, t: 0 };
async function deleteVideo(v, btn) {
  if (delArm.id !== v.id || Date.now() - delArm.t > 3000) { delArm = { id: v.id, t: Date.now() }; btn.classList.add("arm"); toast("Tap delete again to remove this video"); setTimeout(() => btn.classList.remove("arm"), 3000); return; }
  delArm = { id: null, t: 0 };
  try { await D.db.doc("videos/" + v.id).delete(); toast("Video removed"); } catch (er) { toast("Couldn't remove it: " + (er?.message || "no permission")); return; }
  const assets = await use("assets");
  if (assets) { for (const id of partsOf(v)) assets.delete(id).catch(() => { }); if (v.posterId) assets.delete(v.posterId).catch(() => { }); }
  for (const uid of likeSet(v.id)) D.db.doc("likes/" + v.id + "_" + uid).delete().catch(() => { });
  for (const c of commentsOf(v.id)) D.db.doc("comments/" + c.id).delete().catch(() => { });
  if (current === "watch" && watchId === v.id) showTab(backTo);
}
function sectionInto(parent, title, icon, cls, list, opts) {
  if (!list.length) return;
  const h = document.createElement("h2"); h.className = "sec-h"; h.innerHTML = icon || ""; h.append(title); parent.appendChild(h);
  const g = document.createElement("div"); g.className = cls; for (const v of list) g.appendChild(videoCard(v, opts)); parent.appendChild(g);
}
function mixedInto(parent, list, opts = {}) {
  const vids = list.filter(v => !isScroll(v)), scr = list.filter(isScroll);
  if (vids.length) { const g = document.createElement("div"); g.className = "grid wide"; for (const v of vids) g.appendChild(videoCard(v, opts)); parent.appendChild(g); }
  if (scr.length) { const g = document.createElement("div"); g.className = "grid"; for (const v of scr) g.appendChild(videoCard(v, opts)); parent.appendChild(g); }
}
function stateInto(parent, icon, title, text, btnLabel, btnFn) {
  const st = document.createElement("div"); st.className = "center-state"; st.style.height = "auto"; st.style.padding = "48px 16px";
  st.innerHTML = `<div class="ico">${icon}</div>`;
  const h = document.createElement("h2"); h.textContent = title; const p = document.createElement("p"); p.textContent = text; st.append(h, p);
  if (btnLabel) { const b = document.createElement("button"); b.className = "btn primary"; b.textContent = btnLabel; b.onclick = btnFn; st.appendChild(b); }
  parent.appendChild(st);
}

/* ---------------- Home ---------------- */
let homeChip = "foryou", homeQuery = "";
const CHIPS = [["foryou", "For you"], ["following", "Following"], ["trending", "Trending"], ["videos", "Videos"], ["scrolls", "Scrolls"], ["liked", "Liked"]];
function greeting() { const h = new Date().getHours(); return h < 5 ? "Up late" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"; }
function renderHome() {
  if (current !== "home") return;
  const el = $("#home");
  if (!el._built) {
    el._built = true; el.innerHTML = "";
    const wrap = document.createElement("div"); wrap.className = "page-in";
    const hero = document.createElement("div"); hero.className = "hero-h";
    const h1 = document.createElement("h1"); h1.id = "homeHi"; const p = document.createElement("p"); p.id = "homeSub"; hero.append(h1, p);
    const sr = document.createElement("label"); sr.className = "search"; sr.innerHTML = IC.search;
    const si = document.createElement("input"); si.id = "homeSearch"; si.type = "search"; si.placeholder = "Search videos and creators"; si.setAttribute("aria-label", "Search");
    si.addEventListener("input", () => { homeQuery = si.value; renderHomeBody(); });
    sr.appendChild(si);
    const chips = document.createElement("div"); chips.className = "chips"; chips.id = "homeChips";
    for (const [k, l] of CHIPS) { const c = document.createElement("button"); c.className = "chip"; c.dataset.k = k; c.textContent = l; c.onclick = () => { homeChip = k; homeQuery = ""; si.value = ""; renderHomeBody(); }; chips.appendChild(c); }
    const body = document.createElement("div"); body.id = "homeBody"; body.style.cssText = "display:flex;flex-direction:column;gap:18px";
    wrap.append(hero, sr, chips, body); el.appendChild(wrap);
  }
  const h1 = $("#homeHi"); h1.textContent = greeting() + ", ";
  const em = document.createElement("em"); em.textContent = (D.me?.name || "there").split(" ")[0]; h1.append(em);
  const fresh = D.videos.filter(v => !hist.seen[v.id] && v.authorId !== D.myId).length;
  $("#homeSub").textContent = D.videos.length ? (fresh ? `${plural(fresh, "new post")} waiting for you.` : "You're all caught up. Here's what people are loving.") : "Reelcut is brand new. Be the first to post.";
  renderHomeBody();
}
function renderHomeBody() {
  const body = $("#homeBody"); if (!body) return; body.innerHTML = "";
  for (const c of $("#homeChips").children) c.classList.toggle("on", c.dataset.k === homeChip && !homeQuery.trim());
  if (!D.videos.length) return stateInto(body, IC.spark, "Nothing to watch yet", "Tap Create, make something, export it and publish it as a Video or a Scroll.", "Create a video", () => showTab("edit"));
  const tr = trendingIds(), o = { trending: tr };
  const ranked = [...D.videos].sort((a, b) => score(b) - score(a)); // for search: everything
  const rec = recommend([...D.videos]); // for feeds: learned order, unwanted removed
  const q = homeQuery.trim().toLowerCase();
  if (q) {
    const people = Object.entries(D.profiles).filter(([id, p]) => (p.name || "").toLowerCase().includes(q) || (p.handle || "").includes(q.replace(/^@/, ""))).slice(0, 12);
    if (people.length) {
      const h = document.createElement("h2"); h.className = "sec-h"; h.innerHTML = IC.people; h.append("Creators"); body.appendChild(h);
      const row = document.createElement("div"); row.className = "chips";
      for (const [id, p] of people) { const b = document.createElement("button"); b.className = "chip"; b.style.cssText = "display:flex;align-items:center;gap:8px;padding:6px 14px 6px 6px"; b.appendChild(avatar(id, 28)); b.append("@" + p.handle); b.onclick = () => openProfile(id); row.appendChild(b); }
      body.appendChild(row);
    }
    const hits = ranked.filter(v => ((v.title || "") + " " + pname(v.authorId) + " " + phandle(v.authorId)).toLowerCase().includes(q.replace(/^@/, "")));
    if (hits.length) { const h = document.createElement("h2"); h.className = "sec-h"; h.innerHTML = IC.search; h.append(`Results `); const s = document.createElement("small"); s.textContent = plural(hits.length, "post"); h.appendChild(s); body.appendChild(h); mixedInto(body, hits, o); }
    if (!people.length && !hits.length) stateInto(body, IC.search, "No results", `Nothing matches "${homeQuery.trim()}". Try a different word or a username.`);
    return;
  }
  if (homeChip === "foryou") {
    const fol = rec.filter(v => isFollowing(v.authorId) && !hist.seen[v.id]);
    if (fol.length) sectionInto(body, "From people you follow", IC.people, "shelf", fol, o);
    const vids = rec.filter(v => !isScroll(v)), scr = rec.filter(isScroll);
    if (!rec.length) stateInto(body, IC.spark, "You've skipped everything for now", "Search for something, or start your recommendations fresh.", "Start fresh", resetRecs);
    sectionInto(body, "Videos", IC.video, "grid wide", vids.slice(0, 4), o);
    creatorsInto(body);
    sectionInto(body, "Scrolls", IC.scroll, vids.length ? "shelf" : "grid", scr, o);
    sectionInto(body, "More videos", IC.video, "grid wide", vids.slice(4), o);
  } else if (homeChip === "following") {
    const list = D.videos.filter(v => isFollowing(v.authorId));
    if (!list.length) stateInto(body, IC.people, followingOf(D.myId) ? "No posts yet" : "You're not following anyone yet", followingOf(D.myId) ? "People you follow haven't posted yet. Check back soon." : "Tap a creator's name, then Follow, to see their posts here.");
    else mixedInto(body, list, o);
  } else if (homeChip === "trending") {
    const list = D.videos.filter(v => trend(v) > 0).sort((a, b) => trend(b) - trend(a));
    if (!list.length) stateInto(body, IC.flame, "Nothing trending yet", "Videos with the most likes, views and comments this week show up here.");
    else mixedInto(body, list, o);
  } else if (homeChip === "videos") {
    const list = rec.filter(v => !isScroll(v));
    if (!list.length) stateInto(body, IC.video, "No videos yet", "When someone publishes as a Video, it appears here.", "Create a video", () => showTab("edit"));
    else { const g = document.createElement("div"); g.className = "grid wide"; for (const v of list) g.appendChild(videoCard(v, o)); body.appendChild(g); }
  } else if (homeChip === "scrolls") {
    const list = rec.filter(isScroll);
    if (!list.length) stateInto(body, IC.scroll, "No Scrolls yet", "When someone publishes as a Scroll, it appears here.", "Create a Scroll", () => showTab("edit"));
    else { const g = document.createElement("div"); g.className = "grid"; for (const v of list) g.appendChild(videoCard(v, o)); body.appendChild(g); }
  } else if (homeChip === "liked") {
    const list = D.videos.filter(v => likeSet(v.id).has(D.myId));
    if (!list.length) stateInto(body, IC.heart, "No liked videos", "Tap the heart on anything you love and it's saved here.");
    else mixedInto(body, list, o);
  }
}

/* ---------------- profiles + follows ---------------- */
function openProfile(uid) { if (!uid) return; if (uid === D.myId && myVideos().length) return showTab("mine"); profileId = uid; showTab("profile"); $("#profile").scrollTop = 0; }
async function toggleFollow(uid) {
  if (!uid || uid === D.myId) return;
  const ref = D.db.doc("follows/" + D.myId + "_" + uid);
  try {
    if (isFollowing(uid)) { D.follows = D.follows.filter(f => !(f.from === D.myId && f.to === uid)); rerenderAll(); await ref.delete(); }
    else { hist.aff["a:" + uid] = clamp((hist.aff["a:" + uid] || 0) + 2, -12, 12); saveHist(); D.follows = [...D.follows, { from: D.myId, to: uid }]; rerenderAll(); await ref.set({ from: D.myId, to: uid, at: Date.now() }); toast(`Following ${phandle(uid) || pname(uid)}`); }
  } catch (e) { toast("Couldn't update that. Try again."); }
}
function followBtn(uid, cls = "btn primary follow") {
  const b = document.createElement("button"); const on = isFollowing(uid);
  b.className = cls + (on ? " on" : ""); b.textContent = on ? "Following" : "Follow";
  b.onclick = (e) => { e.stopPropagation(); toggleFollow(uid); };
  return b;
}
function renderProfile(el, uid, mine) {
  el.innerHTML = "";
  const wrap = document.createElement("div"); wrap.className = "page-in";
  const p = mine ? D.me : prof(uid);
  const posts = D.videos.filter(v => v.authorId === uid);
  const card = document.createElement("div"); card.className = "prof";
  card.innerHTML = '<div class="banner"></div>';
  const pb = document.createElement("div"); pb.className = "pbody";
  const top = document.createElement("div"); top.className = "ptop";
  top.appendChild(avatar(uid, 84, p));
  const sp = document.createElement("span"); sp.style.flex = "1"; top.appendChild(sp);
  if (mine) { const eb = document.createElement("button"); eb.className = "btn"; eb.innerHTML = IC.edit; eb.append("Edit profile"); eb.onclick = openEditProfile; top.appendChild(eb); }
  else if (uid !== D.myId) top.appendChild(followBtn(uid));
  const nm = document.createElement("h1"); nm.textContent = p?.name || "Someone";
  const hd = document.createElement("div"); hd.className = "h"; hd.textContent = p?.handle ? "@" + p.handle : "";
  pb.append(top, nm, hd);
  if (p?.bio) { const bio = document.createElement("div"); bio.className = "bio"; bio.textContent = p.bio; pb.appendChild(bio); }
  const likes = posts.reduce((a, v) => a + likeCount(v.id), 0), views = posts.reduce((a, v) => a + viewCount(v.id), 0);
  const st = document.createElement("div"); st.className = "stats";
  for (const [n, l, list] of [[posts.length, "posts"], [followersOf(uid), "followers", () => D.follows.filter(f => f.to === uid).map(f => f.from)], [followingOf(uid), "following", () => D.follows.filter(f => f.from === uid).map(f => f.to)], [likes, "likes"], [views, "views"]]) {
    const s = document.createElement("span"); const b = document.createElement("b"); b.textContent = fmtN(n); s.append(b, l);
    if (list) { s.className = "lnk"; s.setAttribute("role", "button"); s.tabIndex = 0; s.onclick = () => openPeople(l[0].toUpperCase() + l.slice(1), list()); }
    st.appendChild(s);
  }
  pb.appendChild(st); card.appendChild(pb); wrap.appendChild(card);
  const nV = posts.filter(v => !isScroll(v)).length, nS = posts.length - nV;
  if (nV && nS) {
    const seg = document.createElement("div"); seg.className = "seg"; seg.style.maxWidth = "440px";
    for (const [k, l] of [["all", `All (${posts.length})`], ["video", `Videos (${nV})`], ["scroll", `Scrolls (${nS})`]]) { const b = document.createElement("button"); b.textContent = l; b.className = profFilter === k ? "on" : ""; b.onclick = () => { profFilter = k; mine ? renderMine() : renderProfilePage(); }; seg.appendChild(b); }
    wrap.appendChild(seg);
  }
  const f = (nV && nS) ? profFilter : "all";
  const shown = posts.filter(v => f === "all" || (f === "video" ? !isScroll(v) : isScroll(v)));
  if (!shown.length) stateInto(wrap, IC.video, "No posts yet", mine ? "Publish something from Create and it shows up here." : "This creator hasn't posted anything yet.");
  else mixedInto(wrap, shown, { mine, trending: trendingIds() });
  el.appendChild(wrap);
}
function renderMine() { if (current === "mine") renderProfile($("#mine"), D.myId, true); }
function renderProfilePage() { if (current !== "profile") return; $("#hTitle").textContent = phandle(profileId) || "Profile"; renderProfile($("#profile"), profileId, false); }
function openEditProfile() {
  const p = D.me; if (!p) return;
  let color = p.color;
  modal.className = "modal"; modal.onclick = null; modal.hidden = false;
  modal.innerHTML = `<form class="card" id="epForm" novalidate><h2>Edit profile</h2>
    <label for="epName">Display name<input class="field-in" id="epName" maxlength="40"></label>
    <label for="epBio">Bio<textarea id="epBio" maxlength="160" placeholder="Tell people what you make"></textarea></label>
    <div><div style="font-size:15px;font-weight:600;margin-bottom:8px">Profile color</div><div class="colors" id="epColors"></div></div>
    <div class="err" id="epErr" hidden></div>
    <div class="row-btns"><button type="button" class="btn ghost" id="epCancel">Cancel</button><button class="btn primary" id="epSave">Save</button></div></form>`;
  $("#epName").value = p.name || ""; $("#epBio").value = p.bio || "";
  const cols = $("#epColors");
  const draw = () => { for (const x of cols.children) x.classList.toggle("on", x.dataset.c === color); };
  for (const c of AV_COLORS) { const b = document.createElement("button"); b.type = "button"; b.style.background = c; b.dataset.c = c; b.setAttribute("aria-label", "Profile color"); b.onclick = () => { color = c; draw(); }; cols.appendChild(b); }
  draw();
  $("#epCancel").onclick = () => modal.hidden = true;
  $("#epForm").addEventListener("submit", async (e) => {
    e.preventDefault();
    const name = $("#epName").value.trim(), bio = $("#epBio").value.trim().slice(0, 160);
    if (!name) { $("#epErr").textContent = "Enter a display name."; $("#epErr").hidden = false; return; }
    const data = profileData({ name: name.slice(0, 40), color, bio });
    try { await D.db.doc("profiles/" + D.myId).set(data); D.me = data; D.profiles[D.myId] = data; modal.hidden = true; toast("Profile saved"); rerenderAll(); }
    catch (er) { $("#epErr").textContent = "Couldn't save. Try again."; $("#epErr").hidden = false; }
  });
}

/* ---------------- likes, comments, share ---------------- */
async function toggleLike(v, forceOn) {
  if (!D.db || !D.myId) return;
  const ref = D.db.doc("likes/" + v.id + "_" + D.myId);
  const set = new Set(likeSet(v.id)); const has = set.has(D.myId);
  if (forceOn && has) return;
  try {
    if (has) { set.delete(D.myId); D.likes.set(v.id, set); rerenderAll(); await ref.delete(); }
    else { learn(v, 1.2); set.add(D.myId); D.likes.set(v.id, set); rerenderAll(); await ref.set({ videoId: v.id, userId: D.myId, at: Date.now() }); }
  } catch (e) { toast("Couldn't save your like. Try again."); }
}
function renderComments(box, v) {
  if (box._vid !== v.id) {
    box._vid = v.id; box.innerHTML = ""; box.classList.add("cmts");
    const h = document.createElement("h2"); h.className = "sec-h"; h.innerHTML = IC.comment; h.append("Comments "); const cnt = document.createElement("small"); h.appendChild(cnt); box._cnt = cnt;
    const f = document.createElement("form"); f.className = "cmt-form"; f.noValidate = true;
    f.appendChild(avatar(D.myId, 34, D.me));
    const inp = document.createElement("input"); inp.maxLength = 500; inp.placeholder = "Add a comment…"; inp.setAttribute("aria-label", "Add a comment");
    const sb = document.createElement("button"); sb.className = "btn primary"; sb.textContent = "Post";
    f.append(inp, sb);
    f.addEventListener("submit", async (e) => {
      e.preventDefault(); const text = inp.value.trim(); if (!text) return;
      sb.disabled = true;
      try { await D.db.collection("comments").add({ videoId: v.id, authorId: D.myId, text: text.slice(0, 500), createdAt: Date.now() }); inp.value = ""; learn(v, 1); }
      catch (er) { toast("Couldn't post your comment. Try again."); }
      sb.disabled = false;
    });
    const list = document.createElement("div"); list.className = "cmts"; box._list = list;
    box.append(h, f, list);
  }
  const items = commentsOf(v.id);
  box._cnt.textContent = items.length ? fmtN(items.length) : "";
  const nodes = items.map(c => {
    const row = document.createElement("div"); row.className = "cmt";
    row.appendChild(avatar(c.authorId, 34, null, true));
    const cb = document.createElement("div"); cb.className = "cb";
    const cn = document.createElement("div"); cn.className = "cn"; cn.textContent = phandle(c.authorId) || pname(c.authorId);
    const ts = document.createElement("span"); ts.textContent = when(c.createdAt); cn.appendChild(ts);
    const tx = document.createElement("div"); tx.className = "ctx"; tx.textContent = censor(c.text, viewerMax());
    cb.append(cn, tx);
    if (c.authorId === D.myId || D.isOwner || v.authorId === D.myId) { const d = document.createElement("button"); d.className = "cdel"; d.textContent = "Delete"; d.onclick = () => D.db.doc("comments/" + c.id).delete().catch(() => toast("Couldn't delete that comment")); cb.appendChild(d); }
    row.appendChild(cb); return row;
  });
  if (!nodes.length) { const p = document.createElement("p"); p.className = "empty"; p.style.margin = "0"; p.textContent = "No comments yet. Say something nice!"; nodes.push(p); }
  box._list.replaceChildren(...nodes);
}
let commentsFor = null;
function openComments(v) {
  commentsFor = v.id;
  modal.className = "modal sheet"; modal.hidden = false; modal.innerHTML = "";
  modal.onclick = (e) => { if (e.target === modal) { modal.hidden = true; commentsFor = null; } };
  const card = document.createElement("div"); card.className = "card"; card.setAttribute("role", "dialog"); card.setAttribute("aria-label", "Comments");
  const box = document.createElement("div"); box.id = "sheetCmts";
  const close = document.createElement("button"); close.className = "btn ghost"; close.textContent = "Close"; close.onclick = () => { modal.hidden = true; commentsFor = null; };
  card.append(box, close); modal.appendChild(card);
  renderComments(box, v);
  focusSoon(() => box.querySelector("input"), 250);
}
function shareLink(v) {
  learn(v, 0.8);
  const url = location.href.split("#")[0] + "#v-" + v.id;
  const fallback = () => {
    modal.className = "modal"; modal.onclick = null; modal.hidden = false;
    modal.innerHTML = `<div class="card"><h2>Share this ${isScroll(v) ? "Scroll" : "video"}</h2><p>Copy this link and send it to anyone who uses Reelcut.</p><input class="field-in" id="shareUrl" readonly><button class="btn primary" id="shareOk">Done</button></div>`;
    const i = $("#shareUrl"); i.value = url; i.focus(); i.select(); $("#shareOk").onclick = () => modal.hidden = true;
  };
  try { navigator.clipboard.writeText(url).then(() => toast("Link copied"), fallback); } catch (e) { fallback(); }
}

/* ---------------- Watch page ---------------- */
function openWatch(id) { if (player && player.id !== id) player.judge(); watchId = id; const v = D.videos.find(x => x.id === id); if (v) learn(v, 0.3); showTab("watch"); $("#watch").scrollTop = 0; }
const SPEEDS = [1, 1.25, 1.5, 2, 0.5];
function makePlayer(v) {
  const parts = partsOf(v), durs = partDurs(v);
  const total = durs.reduce((a, b) => a + b, 0) || (+v.duration || 0);
  const offs = durs.map((_, i) => durs.slice(0, i).reduce((a, b) => a + b, 0));
  const ar = (+v.w > 0 && +v.h > 0) ? v.w / v.h : 16 / 9;
  const wrap = document.createElement("div"); wrap.className = "player";
  wrap.style.aspectRatio = `${ar}`; wrap.style.width = `min(100%, calc(66vh * ${ar.toFixed(4)}))`;
  const mkV = () => { const e = document.createElement("video"); e.playsInline = true; e.setAttribute("playsinline", ""); e.preload = "auto"; e._part = -1; return e; };
  let front = mkV(), back = mkV(), muted = false, wantPlay = false, rate = 1;
  back.hidden = true;
  if (typeof v.posterId === "string" && SAFE_ID.test(v.posterId)) setMedia(front, v.posterId, "poster");
  const assign = (el, i) => { if (el._part === i) return; el._part = i; setMedia(el, parts[i]); };
  const ctl = document.createElement("div"); ctl.className = "pctl";
  const pb = document.createElement("button"); pb.setAttribute("aria-label", "Play"); pb.innerHTML = ICON.play;
  const bar = document.createElement("input"); bar.type = "range"; bar.min = 0; bar.max = Math.max(0.1, total); bar.step = 0.05; bar.value = 0; bar.setAttribute("aria-label", "Seek");
  const tc = document.createElement("span"); tc.className = "tc2"; tc.textContent = `0:00 / ${fmtLen(total)}`;
  const spb = document.createElement("button"); spb.className = "spd"; spb.textContent = "1×"; spb.setAttribute("aria-label", "Playback speed");
  const mb = document.createElement("button"); mb.setAttribute("aria-label", "Mute"); mb.innerHTML = ICON.soundOn;
  const fb = document.createElement("button"); fb.setAttribute("aria-label", "Full screen"); fb.innerHTML = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/></svg>';
  ctl.append(pb, tc, bar, spb, mb, fb);
  const big = document.createElement("div"); big.className = "pz"; big.innerHTML = `<span>${ICON.play}</span>`;
  wrap.append(front, back, big, ctl);
  const now = () => (offs[front._part] || 0) + (front.currentTime || 0);
  let dragging = false;
  const ui = () => {
    const playing = !front.paused;
    pb.innerHTML = playing ? ICON.pause : ICON.play; pb.setAttribute("aria-label", playing ? "Pause" : "Play");
    big.hidden = playing;
    if (!dragging) bar.value = now();
    tc.textContent = `${fmtLen(now())} / ${fmtLen(total)}`;
  };
  // a view counts only after 3/4 of the video has really been played (skipping ahead doesn't count)
  let watched = 0, lastT = null, counted = false;
  const trackWatch = () => {
    const t = now();
    if (lastT != null && !front.paused) { const d = t - lastT; if (d > 0 && d < 1.5) watched += d; }
    lastT = t;
    if (!counted && total > 0 && watched >= total * 0.75) { counted = true; markWatched(v); }
  };
  const go = (i, offset, autoplay) => {
    lastT = null;
    if (back._part === i && front._part !== i) { const o = front; front = back; back = o; o.pause(); }
    else assign(front, i);
    front.hidden = false; back.hidden = true; front.muted = muted; front.playbackRate = rate;
    const setT = () => { try { front.currentTime = offset; } catch (e) { } front.playbackRate = rate; if (autoplay) front.play().catch(() => { }); ui(); };
    if (front.readyState >= 1) setT(); else front.addEventListener("loadedmetadata", setT, { once: true });
    if (parts.length > 1) assign(back, (i + 1) % parts.length);
  };
  for (const el of [front, back]) {
    el.addEventListener("timeupdate", (e) => { if (e.target === front) { ui(); trackWatch(); } });
    el.addEventListener("play", (e) => { if (e.target === front) ui(); });
    el.addEventListener("pause", (e) => { if (e.target === front) ui(); });
    el.addEventListener("ended", (e) => {
      if (e.target !== front) return;
      if (front._part < parts.length - 1) go(front._part + 1, 0, true);
      else { wantPlay = false; go(0, 0, false); }
    });
  }
  const toggle = () => {
    if (front.paused) { wantPlay = true; front.muted = muted; front.play().catch(() => { }); }
    else { wantPlay = false; front.pause(); }
  };
  pb.onclick = (e) => { e.stopPropagation(); toggle(); };
  wrap.addEventListener("click", (e) => { if (!ctl.contains(e.target)) toggle(); });
  bar.addEventListener("input", () => { dragging = true; tc.textContent = `${fmtLen(+bar.value)} / ${fmtLen(total)}`; });
  bar.addEventListener("change", () => {
    dragging = false; const t = clamp(+bar.value, 0, Math.max(0, total - 0.05));
    let i = offs.findIndex((o, k) => t < o + durs[k]); if (i < 0) i = parts.length - 1;
    go(i, t - offs[i], !front.paused || wantPlay);
  });
  spb.onclick = (e) => { e.stopPropagation(); rate = SPEEDS[(SPEEDS.indexOf(rate) + 1) % SPEEDS.length]; front.playbackRate = back.playbackRate = rate; spb.textContent = rate + "×"; };
  mb.onclick = (e) => { e.stopPropagation(); muted = !muted; front.muted = back.muted = muted; mb.innerHTML = muted ? ICON.soundOff : ICON.soundOn; };
  fb.onclick = (e) => { e.stopPropagation(); const r = wrap.requestFullscreen || wrap.webkitRequestFullscreen; if (document.fullscreenElement) document.exitFullscreen?.(); else if (r) Promise.resolve(r.call(wrap)).catch(() => toast("Full screen isn't available here")); else toast("Full screen isn't available here"); };
  go(0, 0, false);
  let judged = false;
  const judge = () => { if (judged || counted) return; judged = true; const part = watched / Math.max(1, total); if (part < 0.25) learn(v, -0.9, "skip"); else learn(v, 0.3); };
  return { el: wrap, id: v.id, judge, pause: () => { wantPlay = false; front.pause(); back.pause(); }, destroy: () => { front.pause(); back.pause(); front.removeAttribute("src"); back.removeAttribute("src"); wrap.remove(); } };
}
function renderWatch() {
  if (current !== "watch") return;
  const v = D.videos.find(x => x.id === watchId);
  const el = $("#watch");
  if (!v) { if (player) { player.destroy(); player = null; } el.innerHTML = ""; const hid = D.allVideos.find(x => x.id === watchId); stateInto(el, IC.video, hid ? `This video is rated ${RATE_LABEL[effRating(hid)]}` : "This video isn't available", hid ? "It isn't available for your age group." : "It may have been deleted.", "Back to Home", () => showTab("home")); return; }
  let wrap = el.querySelector(".page-in");
  if (!player || player.id !== v.id || !wrap) {
    if (player) player.destroy();
    el.innerHTML = ""; wrap = document.createElement("div"); wrap.className = "page-in";
    const cols = document.createElement("div"); cols.className = "wt-cols";
    const left = document.createElement("div"); left.style.cssText = "display:flex;flex-direction:column;gap:18px;min-width:0";
    player = makePlayer(v); left.appendChild(player.el);
    const info = document.createElement("div"); info.className = "wt-info"; left.appendChild(info);
    const cm = document.createElement("div"); cm.className = "wt-cm"; left.appendChild(cm);
    const more = document.createElement("div"); more.className = "wt-more";
    cols.append(left, more); wrap.appendChild(cols); el.appendChild(wrap);
  }
  const info = wrap.querySelector(".wt-info"); info.innerHTML = "";
  const h1 = document.createElement("h1"); h1.textContent = (typeof v.title === "string" && v.title) || "Untitled video";
  const stat = document.createElement("div"); stat.style.cssText = "color:var(--muted);font-size:15px";
  stat.textContent = [plural(viewCount(v.id), "view"), when(+v.createdAt || 0), fmtLen(v.duration), RATE_LABEL[effRating(v)]].join(" · ");
  const row = document.createElement("div"); row.className = "wt-row";
  const who = document.createElement("div"); who.className = "wt-who"; who.appendChild(avatar(v.authorId, 44));
  who.onclick = () => openProfile(v.authorId);
  const wt = document.createElement("div"); const nb = document.createElement("b"); nb.textContent = pname(v.authorId);
  const sm = document.createElement("span"); sm.textContent = [phandle(v.authorId), plural(followersOf(v.authorId), "follower")].filter(Boolean).join(" · ");
  wt.append(nb, sm); who.appendChild(wt); row.appendChild(who);
  if (v.authorId && v.authorId !== D.myId) row.appendChild(followBtn(v.authorId));
  const sp = document.createElement("span"); sp.style.flex = "1"; row.appendChild(sp);
  const liked = likeSet(v.id).has(D.myId);
  const lk = document.createElement("button"); lk.className = "pill" + (liked ? " on" : ""); lk.setAttribute("aria-pressed", String(liked));
  lk.innerHTML = IC.heart; lk.append(fmtN(likeCount(v.id))); lk.onclick = () => toggleLike(v);
  const sh = document.createElement("button"); sh.className = "pill"; sh.innerHTML = IC.share; sh.append("Share"); sh.onclick = () => shareLink(v);
  const sv = document.createElement("button"); sv.className = "pill"; sv.innerHTML = IC.save; sv.append("Save"); sv.onclick = () => openSaveSheet(v);
  row.append(lk, sh, sv);
  if (v.authorId !== D.myId) { const rp = document.createElement("button"); rp.className = "pill"; rp.innerHTML = IC.flag; rp.append("Report"); rp.onclick = () => openReport(v); row.appendChild(rp); }
  if ((v.authorId && v.authorId === D.myId) || D.isOwner) { const del = document.createElement("button"); del.className = "pill"; del.innerHTML = ICON.del; del.append("Delete"); del.onclick = () => deleteVideo(v, del); row.appendChild(del); }
  info.append(h1, stat, row);
  renderComments(wrap.querySelector(".wt-cm"), v);
  const more = wrap.querySelector(".wt-more"); more.innerHTML = "";
  const others = recommend(D.videos.filter(x => x.id !== v.id && !isScroll(x))).slice(0, 10);
  const scr = recommend(D.videos.filter(isScroll)).slice(0, 8);
  sectionInto(more, "Up next", IC.video, "grid wide", others);
  sectionInto(more, "Scrolls", IC.scroll, "shelf", scr);
}

/* ---------------- Scrolls feed ---------------- */
const feed = $("#feed");
let soundOn = false;
const reelNodes = new Map();
const io = new IntersectionObserver((ents) => {
  for (const en of ents) {
    const n = en.target, v = n._front();
    if (en.isIntersecting && en.intersectionRatio > 0.6 && !$("#scrolls").hidden) {
      v.muted = !soundOn; v.play().catch(() => { v.muted = true; v.play().catch(() => { }); }); n._pz.hidden = true;
      if (!n._on) { n._on = true; n._enterAt = Date.now(); n._enterW = n._watched(); }
    } else { n._pauseAll(); judgeReel(n); }
  }
}, { root: feed, threshold: [0, 0.6, 1] });
function judgeReel(n) {
  if (!n._on) return; n._on = false;
  const v = n._video, secs = (Date.now() - n._enterAt) / 1000, part = (n._watched() - n._enterW) / Math.max(1, n._total);
  if (n._counted()) return;                        // finished 3/4 or more: already learned as "liked it"
  if (secs < 1.5) learn(v, -1.2, "skip");          // flicked past
  else if (part < 0.25) learn(v, -0.8, "skip");    // gave up early
  else learn(v, 0.3);                              // watched a good chunk
}
let feedOrder = null;
function openScrollsAt(id) {
  if (feedOrder && !feedOrder.includes(id)) feedOrder.unshift(id);
  if (!feedOrder) { feedOrder = recommend(D.videos.filter(isScroll)).map(v => v.id); if (!feedOrder.includes(id)) feedOrder.unshift(id); }
  scrollsJump = true;
  showTab("scrolls");
  requestAnimationFrame(() => { const n = reelNodes.get(id); if (n) feed.scrollTop = n.offsetTop; });
}
let scrollsJump = false;
function renderFeed() {
  const all = D.videos.filter(isScroll), byId = new Map(all.map(v => [v.id, v]));
  if (!feedOrder) feedOrder = recommend(all).map(v => v.id);
  for (const v of all) if (!feedOrder.includes(v.id) && (v.authorId === D.myId || !unwanted(v))) feedOrder.push(v.id); // brand new posts join at the end
  const scrollsOnly = feedOrder.map(id => byId.get(id)).filter(Boolean);
  if (!scrollsOnly.length && all.length) {
    for (const n of reelNodes.values()) { io.unobserve(n); n._pauseAll(); }
    reelNodes.clear(); feed.innerHTML = "";
    stateInto(feed, IC.scroll, "You've skipped everything for now", "Scrolls you skip stop showing up. Start fresh to see everything again.", "Start fresh", resetRecs);
    feed.lastChild.style.height = "100%"; return;
  }
  if (!scrollsOnly.length) {
    for (const n of reelNodes.values()) { io.unobserve(n); n._pauseAll(); }
    reelNodes.clear(); feed.innerHTML = "";
    stateInto(feed, IC.scroll, "No Scrolls yet", "Make something in Create, tap Export, choose Scroll, then publish. It shows up here for everyone.", "Create a Scroll", () => showTab("edit"));
    feed.lastChild.style.height = "100%"; return;
  }
  feed.querySelector(".center-state")?.remove();
  const keep = new Set(scrollsOnly.map(d => d.id));
  for (const [id, n] of reelNodes) if (!keep.has(id)) { io.unobserve(n); n._pauseAll(); n.remove(); reelNodes.delete(id); }
  let prev = null;
  for (const d of scrollsOnly) {
    let n = reelNodes.get(d.id);
    if (!n) { n = makeReel(d); reelNodes.set(d.id, n); io.observe(n); }
    n._video = d;
    n._who.textContent = phandle(d.authorId) || pname(d.authorId);
    n._avw.replaceChildren(avatar(d.authorId, 34));
    n._fb.hidden = !d.authorId || d.authorId === D.myId || isFollowing(d.authorId);
    n._ttl.textContent = typeof d.title === "string" ? d.title : ""; n._ttl.hidden = !d.title;
    n._when.textContent = [plural(viewCount(d.id), "view"), when(+d.createdAt || 0), d.duration ? fmtLen(d.duration) : ""].filter(Boolean).join(" · ");
    n._del.hidden = !(d.authorId && d.authorId === D.myId) && !D.isOwner;
    const liked = likeSet(d.id).has(D.myId);
    n._like.classList.toggle("on", liked); n._like.setAttribute("aria-pressed", String(liked));
    n._likeN.textContent = fmtN(likeCount(d.id));
    n._cmN.textContent = fmtN(commentsOf(d.id).length);
    const want = prev ? prev.nextSibling : feed.firstChild;
    if (want !== n) feed.insertBefore(n, want);
    prev = n;
  }
}
function sideBtn(icon, label, cls = "") { const b = document.createElement("button"); b.className = cls; b.setAttribute("aria-label", label); const i = document.createElement("i"); i.innerHTML = icon; const s = document.createElement("small"); b.append(i, s); return [b, s, i]; }
function makeReel(d) {
  const parts = partsOf(d), durs = partDurs(d), offs = durs.map((_, i) => durs.slice(0, i).reduce((a, b) => a + b, 0)), total = durs.reduce((a, b) => a + b, 0) || 1;
  const n = document.createElement("section"); n.className = "reel"; n._video = d;
  const fr = document.createElement("div"); fr.className = "frame";
  const mkV = () => { const v = document.createElement("video"); v.playsInline = true; v.setAttribute("playsinline", ""); v.muted = true; v.preload = "metadata"; return v; };
  let front = mkV(), back = mkV(), cur = 0;
  setMedia(front, parts[0]);
  if (typeof d.posterId === "string" && SAFE_ID.test(d.posterId)) setMedia(front, d.posterId, "poster");
  back.hidden = true;
  const prog = document.createElement("div"); prog.className = "prog"; const pi = document.createElement("i"); prog.appendChild(pi);
  let watched = 0, lastT = null, counted = false;
  const onTime = (e) => {
    if (e.target !== front) return;
    const t = (offs[cur] || 0) + front.currentTime;
    pi.style.width = Math.min(100, t / total * 100) + "%";
    if (lastT != null && !front.paused) { const d = t - lastT; if (d > 0 && d < 1.5) watched += d; } // loops and jumps don't add time
    lastT = t;
    if (!counted && watched >= total * 0.75) { counted = true; markWatched(n._video); }
  };
  front.addEventListener("timeupdate", onTime); back.addEventListener("timeupdate", onTime);
  if (parts.length === 1) front.loop = true;
  else {
    back.preload = "auto"; setMedia(back, parts[1]);
    const onEnded = (ev) => {
      if (ev.target !== front) return;
      cur = (cur + 1) % parts.length;
      const old = front; front = back; back = old;
      front.currentTime = 0; front.muted = !soundOn; front.hidden = false; back.hidden = true;
      front.play().catch(() => { });
      back.removeAttribute("poster"); setMedia(back, parts[(cur + 1) % parts.length]);
    };
    front.addEventListener("ended", onEnded); back.addEventListener("ended", onEnded);
  }
  const pz = document.createElement("div"); pz.className = "pz"; pz.hidden = true; pz.innerHTML = `<span>${ICON.play}</span>`;
  const meta = document.createElement("div"); meta.className = "meta";
  const who = document.createElement("div"); who.className = "who"; const avw = document.createElement("span"); const wn = document.createElement("span");
  const fbtn = document.createElement("button"); fbtn.className = "fbtn"; fbtn.textContent = "Follow"; fbtn.onclick = (e) => { e.stopPropagation(); toggleFollow(n._video.authorId); };
  who.append(avw, wn, fbtn); who.onclick = (e) => { e.stopPropagation(); openProfile(n._video.authorId); };
  const ttl = document.createElement("div"); ttl.className = "ttl"; const wh = document.createElement("div"); wh.className = "when";
  meta.append(who, ttl, wh);
  const side = document.createElement("div"); side.className = "side";
  const [like, likeN] = sideBtn(IC.heart, "Like", "likebtn"); like.onclick = (e) => { e.stopPropagation(); toggleLike(n._video); };
  const [cmb, cmN] = sideBtn(IC.comment, "Comments"); cmb.onclick = (e) => { e.stopPropagation(); openComments(n._video); };
  const [shb, shN] = sideBtn(IC.more, "More"); shN.textContent = "More"; shb.onclick = (e) => { e.stopPropagation(); openMore(n._video); };
  const [snd, sndN, sndI] = sideBtn(soundOn ? ICON.soundOn : ICON.soundOff, "Sound", "snd"); sndN.textContent = soundOn ? "On" : "Off";
  snd.onclick = (e) => { e.stopPropagation(); soundOn = !soundOn; for (const r of reelNodes.values()) { r._sndI.innerHTML = soundOn ? ICON.soundOn : ICON.soundOff; r._sndN.textContent = soundOn ? "On" : "Off"; r._front().muted = !soundOn; } };
  const [del, delN] = sideBtn(ICON.del, "Delete video", "del"); delN.textContent = "Delete";
  del.onclick = (e) => { e.stopPropagation(); deleteVideo(n._video, del); };
  side.append(like, cmb, shb, snd, del);
  fr.append(front, back, pz, meta, side, prog); n.appendChild(fr);
  // single tap = pause/play, double tap = like with a heart burst
  let lastTap = 0, tapT = null;
  fr.addEventListener("click", (e) => {
    if (side.contains(e.target) || who.contains(e.target)) return;
    const t = Date.now();
    if (t - lastTap < 280) {
      clearTimeout(tapT); lastTap = 0;
      const r = fr.getBoundingClientRect(); const bu = document.createElement("div"); bu.className = "burst";
      bu.style.left = (e.clientX - r.left) + "px"; bu.style.top = (e.clientY - r.top) + "px"; bu.innerHTML = IC.heartFill;
      fr.appendChild(bu); setTimeout(() => bu.remove(), 850);
      toggleLike(n._video, true); return;
    }
    lastTap = t;
    tapT = setTimeout(() => { const v = front; if (v.paused) { v.play().catch(() => { }); pz.hidden = true; } else { v.pause(); pz.hidden = false; } }, 280);
  });
  Object.assign(n, { _watched: () => watched, _counted: () => counted, _total: total, _who: wn, _avw: avw, _fb: fbtn, _ttl: ttl, _when: wh, _del: del, _pz: pz, _like: like, _likeN: likeN, _cmN: cmN, _sndI: sndI, _sndN: sndN, _front: () => front, _pauseAll: () => { front.pause(); back.pause(); } });
  return n;
}

/* ---------------- age + content ratings ----------------
   0 = all ages · 15 = some swearing (ages 15+) · 18 = strong language or mature (18+) */
const RATE_LABEL = { 0: "All ages", 15: "15+", 18: "18+" };
const MILD_W = ["damn", "dammit", "hell", "crap", "crappy", "shit", "shitty", "bullshit", "ass", "asshole", "bitch", "bitchy", "bastard", "piss", "pissed", "dick", "douche", "bollocks", "arse", "wtf", "stfu", "screw you", "sucks"];
const STRONG_W = ["fuck\\w*", "f+u+c+k\\w*", "fck\\w*", "motherf\\w*", "cunt\\w*", "porn\\w*", "nude\\w*", "naked", "sex", "sexy", "xxx", "nsfw", "boobs?", "tits?", "pussy", "cock\\w*", "slut\\w*", "whore\\w*", "rape\\w*", "nigg\\w*", "fag\\w*", "retard\\w*", "kys", "kill yourself"];
const MILD_RE = new RegExp("\\b(" + MILD_W.join("|") + ")\\b", "gi");
const STRONG_RE = new RegExp("\\b(" + STRONG_W.join("|") + ")\\b", "gi");
const deLeet = (s) => String(s || "").toLowerCase().replace(/[0@4]/g, m => ({ "0": "o", "@": "a", "4": "a" }[m])).replace(/[1!]/g, "i").replace(/3/g, "e").replace(/[$5]/g, "s").replace(/[*._-](?=\w)/g, "");
function detectRating(text) {
  const t = deLeet(text);
  STRONG_RE.lastIndex = 0; MILD_RE.lastIndex = 0;
  if (STRONG_RE.test(t)) return 18;
  if (MILD_RE.test(t)) return 15;
  return 0;
}
function censor(text, max) {
  const mask = (w) => w[0] + "*".repeat(Math.max(1, w.length - 1));
  let out = String(text || "");
  if (max < 18) out = out.replace(STRONG_RE, mask);
  if (max < 15) out = out.replace(MILD_RE, mask);
  return out;
}
function ageFrom(birth) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(birth || ""); if (!m) return null;
  const now = new Date(); let a = now.getFullYear() - +m[1];
  if (now.getMonth() + 1 < +m[2] || (now.getMonth() + 1 === +m[2] && now.getDate() < +m[3])) a--;
  return a;
}
const myAge = () => ageFrom(D.account?.birth);
function viewerMax() { const a = myAge(); if (a == null) return 0; return a < 15 ? 0 : a < 18 ? 15 : 18; }
const canChat = () => (myAge() ?? 0) >= 13;
function effRating(v) {
  let r = Math.max(+v.rating || 0, +v.autoRating || 0);
  const rp = D.reports.get(v.id);
  if (rp) { if (rp.n18 >= 2 || rp.owner === 18) r = Math.max(r, 18); else if (rp.n15 + rp.n18 >= 2 || rp.owner === 15) r = Math.max(r, 15); }
  return r === 18 ? 18 : r >= 15 ? 15 : 0;
}
const canSee = (v) => v.authorId === D.myId || effRating(v) <= viewerMax();
function applyAgeFilter() { D.videos = D.allVideos.filter(canSee); }
function openReport(v) {
  modal.className = "modal sheet"; modal.hidden = false; modal.onclick = (e) => { if (e.target === modal) modal.hidden = true; };
  modal.innerHTML = `<div class="card" role="dialog" aria-label="Report"><h2>Report this ${isScroll(v) ? "Scroll" : "video"}</h2>
    <p>Reports help keep Reelcut right for every age. When enough people report something, it's hidden from younger viewers.</p>
    <button class="btn" data-l="15">It has swearing</button>
    <button class="btn" data-l="18">It's highly inappropriate</button>
    <button class="btn ghost" id="rpCancel">Cancel</button></div>`;
  $("#rpCancel").onclick = () => modal.hidden = true;
  for (const b of modal.querySelectorAll("[data-l]")) b.onclick = async () => {
    learn(v, -3, "skip"); learn(v, 0, "skip");
    try { await D.db.doc("reports/" + v.id + "_" + D.myId).set({ videoId: v.id, by: D.myId, level: +b.dataset.l, at: Date.now() }); modal.hidden = true; toast("Thanks. We've noted your report."); }
    catch (e) { toast("Couldn't send your report. Try again."); }
  };
}
/* ---------------- Library: folders inside folders ---------------- */
let libPath = [], libUnsub = null;
const libRef = () => D.db.collection("data/users/" + D.myId).doc("library"); // private to this person
function cleanLib(d) {
  const folders = Array.isArray(d?.folders) ? d.folders.filter(f => f && typeof f.id === "string" && typeof f.name === "string").map(f => ({ id: f.id, name: f.name.slice(0, 40), parent: typeof f.parent === "string" ? f.parent : null, videos: Array.isArray(f.videos) ? f.videos.filter(x => typeof x === "string") : [], at: +f.at || 0 })) : [];
  return { folders };
}
function startLib() {
  if (libUnsub) libUnsub();
  D.lib = { folders: [] };
  libUnsub = libRef().onSnapshot((snap) => { D.lib = cleanLib(snap.exists ? snap.data() : null); renderLibrary(); refreshSaveSheet(); }, () => { });
}
async function saveLib() { try { await libRef().set({ folders: D.lib.folders, updatedAt: Date.now() }); } catch (e) { toast("Couldn't save your folders. Try again."); } }
const folderById = (id) => D.lib.folders.find(f => f.id === id);
const childFolders = (pid) => D.lib.folders.filter(f => f.parent === pid).sort((a, b) => a.name.localeCompare(b.name));
function descendants(id) { const out = []; const walk = (p) => { for (const f of D.lib.folders.filter(x => x.parent === p)) { out.push(f.id); walk(f.id); } }; walk(id); return out; }
function folderCounts(id) { const f = folderById(id); return { folders: childFolders(id).length, videos: (f?.videos || []).filter(v => D.videos.some(x => x.id === v)).length }; }
function createFolder(name, parent) { const f = { id: "f" + Date.now().toString(36) + Math.random().toString(36).slice(2, 6), name: name.slice(0, 40), parent: parent || null, videos: [], at: Date.now() }; D.lib.folders.push(f); saveLib(); renderLibrary(); refreshSaveSheet(); return f; }
function toggleInFolder(fid, vid) { const f = folderById(fid); if (!f) return; const i = f.videos.indexOf(vid); if (i < 0) learn(D.videos.find(x => x.id === vid), 1); if (i >= 0) f.videos.splice(i, 1); else f.videos.push(vid); saveLib(); renderLibrary(); refreshSaveSheet(); return i < 0; }
function nameDialog(title, initial, cb) {
  modal.className = "modal"; modal.onclick = null; modal.hidden = false;
  modal.innerHTML = `<form class="card" id="ndForm" novalidate><h2></h2><input class="field-in" id="ndIn" maxlength="40" placeholder="Folder name" aria-label="Folder name"><div class="err" id="ndErr" hidden></div><div class="row-btns"><button type="button" class="btn ghost" id="ndCancel">Cancel</button><button class="btn primary">Save</button></div></form>`;
  modal.querySelector("h2").textContent = title; const i = $("#ndIn"); i.value = initial || ""; focusSoon(i, 60, true);
  $("#ndCancel").onclick = () => modal.hidden = true;
  $("#ndForm").addEventListener("submit", (e) => { e.preventDefault(); const v = i.value.trim(); if (!v) { $("#ndErr").textContent = "Give the folder a name."; $("#ndErr").hidden = false; return; } modal.hidden = true; cb(v); });
}
const FOLDER_IC = '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M3 6.5A2.5 2.5 0 0 1 5.5 4h4l2 2.5h7A2.5 2.5 0 0 1 21 9v8.5a2.5 2.5 0 0 1-2.5 2.5h-13A2.5 2.5 0 0 1 3 17.5z"/></svg>';
let libDelArm = 0;
function renderLibrary() {
  if (current !== "library") return;
  if (libPath.length && !folderById(libPath[libPath.length - 1])) libPath = libPath.filter(folderById);
  const here = libPath[libPath.length - 1] || null, f = here ? folderById(here) : null;
  const el = $("#library"); el.innerHTML = "";
  const wrap = document.createElement("div"); wrap.className = "page-in";
  const crumbs = document.createElement("nav"); crumbs.className = "crumbs"; crumbs.setAttribute("aria-label", "Folder path");
  const crumb = (label, depth) => { const b = document.createElement("button"); b.textContent = label; b.onclick = () => { libPath = libPath.slice(0, depth); renderLibrary(); }; return b; };
  crumbs.appendChild(crumb("Library", 0));
  libPath.forEach((id, i) => { crumbs.append(" › "); crumbs.appendChild(crumb(folderById(id)?.name || "Folder", i + 1)); });
  wrap.appendChild(crumbs);
  const head = document.createElement("div"); head.className = "lib-head";
  const h1 = document.createElement("h1"); h1.textContent = f ? f.name : "Library"; head.appendChild(h1);
  const acts = document.createElement("div"); acts.className = "row-btns";
  const nb = document.createElement("button"); nb.className = "btn primary"; nb.innerHTML = FOLDER_IC; nb.append(f ? "New folder inside" : "New folder");
  nb.onclick = () => nameDialog(f ? `New folder in "${f.name}"` : "New folder", "", (n) => { createFolder(n, here); toast(`Folder "${n}" created`); });
  acts.appendChild(nb);
  if (f) {
    const rn = document.createElement("button"); rn.className = "btn"; rn.innerHTML = IC.edit; rn.append("Rename");
    rn.onclick = () => nameDialog("Rename folder", f.name, (n) => { f.name = n.slice(0, 40); saveLib(); renderLibrary(); });
    const dl = document.createElement("button"); dl.className = "btn danger"; dl.innerHTML = ICON.del; dl.append("Delete");
    dl.onclick = () => {
      if (Date.now() - libDelArm > 3000) { libDelArm = Date.now(); toast("Tap Delete again to remove this folder and everything inside it"); return; }
      const gone = new Set([f.id, ...descendants(f.id)]); D.lib.folders = D.lib.folders.filter(x => !gone.has(x.id)); libPath.pop(); saveLib(); renderLibrary(); toast("Folder deleted");
    };
    acts.append(rn, dl);
  }
  head.appendChild(acts); wrap.appendChild(head);
  if (!f) {
    const quick = document.createElement("div"); quick.className = "ftiles";
    const qt = (icon, name, sub, fn) => { const b = document.createElement("button"); b.className = "ftile q"; b.innerHTML = `<span class="fi">${icon}</span>`; const t = document.createElement("span"); t.className = "fn"; t.textContent = name; const s = document.createElement("span"); s.className = "fs"; s.textContent = sub; b.append(t, s); b.onclick = fn; return b; };
    const mine = myVideos().length;
    if (mine) quick.appendChild(qt(IC.video, "Your videos", plural(mine, "post"), () => showTab("mine")));
    const liked = D.videos.filter(v => likeSet(v.id).has(D.myId)).length;
    quick.appendChild(qt(IC.heart, "Liked", plural(liked, "video"), () => { homeChip = "liked"; showTab("home"); }));
    wrap.appendChild(quick);
  }
  const subs = childFolders(here);
  if (subs.length) {
    const h = document.createElement("h2"); h.className = "sec-h"; h.innerHTML = FOLDER_IC; h.append("Folders"); wrap.appendChild(h);
    const g = document.createElement("div"); g.className = "ftiles";
    for (const s of subs) {
      const c = folderCounts(s.id); const b = document.createElement("button"); b.className = "ftile"; b.innerHTML = `<span class="fi">${FOLDER_IC}</span>`;
      const t = document.createElement("span"); t.className = "fn"; t.textContent = s.name;
      const st = document.createElement("span"); st.className = "fs"; st.textContent = [c.folders ? plural(c.folders, "folder") : "", plural(c.videos, "video")].filter(Boolean).join(" · ");
      b.append(t, st); b.onclick = () => { libPath = [...libPath, s.id]; renderLibrary(); $("#library").scrollTop = 0; }; g.appendChild(b);
    }
    wrap.appendChild(g);
  }
  if (f) {
    const vids = f.videos.map(id => D.videos.find(v => v.id === id)).filter(Boolean);
    if (vids.length) { const h = document.createElement("h2"); h.className = "sec-h"; h.innerHTML = IC.video; h.append("Videos"); wrap.appendChild(h); mixedInto(wrap, vids, { folder: f.id }); }
    if (!vids.length && !subs.length) stateInto(wrap, FOLDER_IC, "This folder is empty", "Tap Save on any video or Scroll to put it here, or make a folder inside this one.");
  } else if (!subs.length) stateInto(wrap, FOLDER_IC, "Make your first folder", "Folders keep your favorite videos organized. You can put folders inside folders as deep as you like.");
  el.appendChild(wrap);
}
let saveFor = null;
function openSaveSheet(v) {
  saveFor = v.id;
  modal.className = "modal sheet"; modal.hidden = false; modal.innerHTML = "";
  modal.onclick = (e) => { if (e.target === modal) { modal.hidden = true; saveFor = null; } };
  const card = document.createElement("div"); card.className = "card"; card.setAttribute("role", "dialog"); card.setAttribute("aria-label", "Save to folder");
  card.innerHTML = `<h2>Save to folder</h2><div class="ftree" id="ftree"></div>
    <form class="cmt-form" id="sfNew" novalidate><input id="sfName" maxlength="40" placeholder="New folder name" aria-label="New folder name"><button class="btn primary">Create</button></form>
    <button class="btn ghost" id="sfDone">Done</button>`;
  modal.appendChild(card);
  $("#sfDone").onclick = () => { modal.hidden = true; saveFor = null; };
  $("#sfNew").addEventListener("submit", (e) => { e.preventDefault(); const n = $("#sfName").value.trim(); if (!n) return; const f = createFolder(n, null); toggleInFolder(f.id, v.id); $("#sfName").value = ""; toast(`Saved to "${n}"`); });
  refreshSaveSheet();
}
function refreshSaveSheet() {
  const tree = $("#ftree"); if (!tree || !saveFor || modal.hidden) return;
  tree.innerHTML = "";
  const walk = (pid, depth) => {
    for (const f of childFolders(pid)) {
      const on = f.videos.includes(saveFor);
      const b = document.createElement("button"); b.className = "frow" + (on ? " on" : ""); b.setAttribute("role", "checkbox"); b.setAttribute("aria-checked", String(on));
      b.style.paddingLeft = (12 + depth * 22) + "px";
      b.innerHTML = `<span class="fi">${FOLDER_IC}</span>`; const t = document.createElement("span"); t.className = "fn"; t.textContent = f.name;
      const ck = document.createElement("span"); ck.className = "ck"; ck.textContent = on ? "✓" : "";
      b.append(t, ck);
      b.onclick = () => { const added = toggleInFolder(f.id, saveFor); toast(added ? `Saved to "${f.name}"` : `Removed from "${f.name}"`); };
      tree.appendChild(b); walk(f.id, depth + 1);
    }
  };
  walk(null, 0);
  if (!tree.children.length) { const p = document.createElement("p"); p.className = "empty"; p.style.margin = "0"; p.textContent = "You don't have any folders yet. Name one below."; tree.appendChild(p); }
}
/* ---------------- Chats + calls (13+, trusted contacts only, end-to-end encrypted) ---------------- */
const b64 = (buf) => btoa(String.fromCharCode(...new Uint8Array(buf)));
const unb64 = (s) => Uint8Array.from(atob(s), c => c.charCodeAt(0));
const normPhone = (p) => String(p || "").replace(/\D/g, "").slice(-10);
const normEmail = (e) => String(e || "").trim().toLowerCase();
async function sha(s) { return hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode("reelcut:" + s))); }
async function contactKeysFor(phone, email) {
  const ks = [];
  if (normPhone(phone).length >= 7) ks.push(await sha("p:" + normPhone(phone)));
  if (EMAIL_RE.test(normEmail(email))) ks.push(await sha("e:" + normEmail(email)));
  return ks;
}
async function genChatKeys() {
  const kp = await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveKey"]);
  const pub = await crypto.subtle.exportKey("jwk", kp.publicKey), priv = await crypto.subtle.exportKey("jwk", kp.privateKey);
  return { pub: { kty: pub.kty, crv: pub.crv, x: pub.x, y: pub.y }, priv };
}
const cleanPub = (k) => k && typeof k.x === "string" && typeof k.y === "string" ? { kty: "EC", crv: "P-256", x: k.x, y: k.y } : null;
const pairKeys = new Map();
async function pairKey(uid) {
  if (pairKeys.has(uid)) return pairKeys.get(uid);
  const theirs = cleanPub(prof(uid)?.pubKey); if (!theirs || !D.account?.priv) throw new Error("no keys");
  const p = (async () => {
    const priv = await crypto.subtle.importKey("jwk", D.account.priv, { name: "ECDH", namedCurve: "P-256" }, false, ["deriveKey"]);
    const pub = await crypto.subtle.importKey("jwk", theirs, { name: "ECDH", namedCurve: "P-256" }, false, []);
    return crypto.subtle.deriveKey({ name: "ECDH", public: pub }, priv, { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
  })();
  pairKeys.set(uid, p); return p;
}
const pairId = (a, b) => [a, b].sort().join("__");
const isTrustedBy = (from, to) => D.trust.some(t => t.from === from && t.to === to);
const mutual = (uid) => isTrustedBy(D.myId, uid) && isTrustedBy(uid, D.myId) && !!prof(uid)?.chat && canChat();
/* contacts live in the private account doc; matching uses hashed phone/email keys that people publish on their profile */
const myContacts = () => Array.isArray(D.account?.contacts) ? D.account.contacts : [];
function contactUid(c) { for (const [uid, p] of Object.entries(D.profiles)) if (uid !== D.myId && Array.isArray(p.contactKeys) && p.contactKeys.includes(c.key)) return uid; return null; }
async function saveContacts(list) { D.account.contacts = list; await accountRef().update({ contacts: list }); syncTrust(); renderChats(); }
let trustT = null;
function syncTrust() {
  clearTimeout(trustT); trustT = setTimeout(async () => {
    if (!canChat() || !D.db) return;
    const want = new Set(myContacts().map(contactUid).filter(Boolean));
    const have = new Set(D.trust.filter(t => t.from === D.myId).map(t => t.to));
    for (const uid of want) if (!have.has(uid)) D.db.doc("trust/" + D.myId + "_" + uid).set({ from: D.myId, to: uid, at: Date.now() }).catch(() => { });
    for (const uid of have) if (!want.has(uid)) D.db.doc("trust/" + D.myId + "_" + uid).delete().catch(() => { });
  }, 300);
}
async function addContacts(entries) {
  const list = [...myContacts()]; let added = 0;
  for (const e of entries) {
    const val = (e.value || "").trim(); if (!val) continue;
    const isMail = val.includes("@");
    if (isMail ? !EMAIL_RE.test(normEmail(val)) : normPhone(val).length < 7) continue;
    const key = await sha(isMail ? "e:" + normEmail(val) : "p:" + normPhone(val));
    if (list.some(c => c.key === key)) continue;
    list.push({ name: String(e.name || val).slice(0, 60), value: val.slice(0, 120), kind: isMail ? "email" : "phone", key }); added++;
  }
  if (added) { await saveContacts(list); toast(`Added ${plural(added, "contact")}`); } else toast("No new contacts to add");
}
async function pickContacts() {
  if (navigator.contacts && navigator.contacts.select) {
    try {
      const props = await navigator.contacts.getProperties?.() || ["name", "tel", "email"];
      const res = await navigator.contacts.select(["name", "tel", "email"].filter(p => props.includes(p)), { multiple: true });
      const entries = [];
      for (const r of res) { const nm = (r.name && r.name[0]) || ""; for (const t of r.tel || []) entries.push({ name: nm, value: t }); for (const m of r.email || []) entries.push({ name: nm, value: m }); }
      return addContacts(entries);
    } catch (e) { if (e?.name !== "AbortError") toast("Your contacts couldn't be opened. Add people by phone or email instead."); return; }
  }
  toast("This device doesn't let apps open your contacts list. Add people by phone number or email instead.", 4200);
  addContactDialog();
}
function addContactDialog() {
  modal.className = "modal"; modal.onclick = null; modal.hidden = false;
  modal.innerHTML = `<form class="card" id="acForm" novalidate><h2>Add a contact</h2><p>Enter the phone number or iMessage email they use on Reelcut.</p>
    <label for="acName">Name<input class="field-in" id="acName" maxlength="60" placeholder="Alex"></label>
    <label for="acVal">Phone number or iMessage email<input class="field-in" id="acVal" maxlength="120" inputmode="email" placeholder="(555) 123-4567 or alex@icloud.com"></label>
    <div class="err" id="acErr" hidden></div>
    <div class="row-btns"><button type="button" class="btn ghost" id="acCancel">Cancel</button><button class="btn primary">Add</button></div></form>`;
  $("#acCancel").onclick = () => modal.hidden = true;
  focusSoon(() => $("#acName"), 60);
  $("#acForm").addEventListener("submit", async (e) => {
    e.preventDefault(); const v = $("#acVal").value.trim();
    if (!(v.includes("@") ? EMAIL_RE.test(normEmail(v)) : normPhone(v).length >= 7)) { $("#acErr").textContent = "Enter a phone number with at least 7 digits or a valid email."; $("#acErr").hidden = false; return; }
    modal.hidden = true; await addContacts([{ name: $("#acName").value.trim() || v, value: v }]);
  });
}
function callLinks(c, wrap) {
  const tel = c.kind === "phone" ? "+" + String(c.value).replace(/[^\d]/g, "") : null;
  const mk = (href, label, icon) => { const a = document.createElement("a"); a.className = "btn"; a.href = href; a.innerHTML = icon; a.append(label); return a; };
  if (tel) wrap.appendChild(mk("tel:" + tel, "Call", IC.phone));
  wrap.appendChild(mk("facetime:" + (tel || c.value), "FaceTime", IC.cam));
}
let chatWith = null, chatUnsub = null, chatMsgs = [];
function renderChats() {
  if (current !== "chats") return;
  const el = $("#chats"); el.innerHTML = "";
  const wrap = document.createElement("div"); wrap.className = "page-in";
  if (!canChat()) {
    stateInto(wrap, IC.comment, "Chats and calls are for ages 13 and up", myAge() == null ? "Add your birthday in your account to use chats." : "You can still watch, like, comment and make videos.");
    el.appendChild(wrap); return;
  }
  const hero = document.createElement("div"); hero.className = "hero-h";
  hero.innerHTML = "<h1>Chats</h1><p>You can chat and call only with people who are in your contacts and have you in theirs. Chats are end-to-end encrypted.</p>";
  wrap.appendChild(hero);
  const acts = document.createElement("div"); acts.className = "row-btns"; acts.style.maxWidth = "520px";
  const pk = document.createElement("button"); pk.className = "btn primary"; pk.innerHTML = IC.people; pk.append("Find from my contacts"); pk.onclick = pickContacts;
  const ad = document.createElement("button"); ad.className = "btn"; ad.innerHTML = ICON.plus; ad.append("Add by phone or email"); ad.onclick = addContactDialog;
  acts.append(pk, ad); wrap.appendChild(acts);
  const list = myContacts();
  if (!list.length) { stateInto(wrap, IC.people, "No contacts yet", "Add the people you know. When they add you back, you can chat and call."); el.appendChild(wrap); return; }
  const rows = list.map(c => ({ c, uid: contactUid(c) })).sort((a, b) => (mutual(b.uid) - mutual(a.uid)) || a.c.name.localeCompare(b.c.name));
  const box = document.createElement("div"); box.className = "clist";
  for (const { c, uid } of rows) {
    const r = document.createElement("div"); r.className = "crow";
    r.appendChild(uid ? avatar(uid, 46, null, true) : avatar(null, 46, { name: c.name, color: "#8b93a7" }));
    const t = document.createElement("div"); t.className = "ct2";
    const n = document.createElement("b"); n.textContent = c.name;
    const s = document.createElement("span");
    const ok = uid && mutual(uid);
    s.textContent = !uid ? "Not on Reelcut yet" : !prof(uid)?.chat ? (phandle(uid) + " · can't chat yet") : ok ? phandle(uid) + " · Trusted" : phandle(uid) + " · Waiting for them to add you";
    s.className = ok ? "ok" : "";
    t.append(n, s); r.appendChild(t);
    const a = document.createElement("div"); a.className = "cacts";
    if (ok) {
      const cb = document.createElement("button"); cb.className = "btn primary"; cb.innerHTML = IC.comment; cb.append("Chat"); cb.onclick = () => openChat(uid, c); a.appendChild(cb);
      callLinks(c, a);
    }
    const rm = document.createElement("button"); rm.className = "icon-btn"; rm.setAttribute("aria-label", "Remove contact"); rm.innerHTML = ICON.del;
    rm.onclick = () => saveContacts(myContacts().filter(x => x.key !== c.key));
    a.appendChild(rm); r.appendChild(a); box.appendChild(r);
  }
  wrap.appendChild(box);
  const note = document.createElement("p"); note.className = "empty"; note.style.fontSize = "14px";
  note.textContent = "Calls open your phone's own Phone or FaceTime app. If someone isn't in your contacts, you can't chat with or call them.";
  wrap.appendChild(note);
  el.appendChild(wrap);
}
function openChat(uid, contact) {
  if (!mutual(uid)) return toast("You can only chat with trusted contacts who added you back.");
  chatWith = { uid, contact }; chatMsgs = [];
  showTab("chat"); $("#hTitle").textContent = contact?.name || pname(uid);
  const el = $("#chat"); el.innerHTML = "";
  const top = document.createElement("div"); top.className = "chat-top";
  top.appendChild(avatar(uid, 40, null, true));
  const tt = document.createElement("div"); tt.style.flex = "1"; tt.style.minWidth = "0"; const b = document.createElement("b"); b.textContent = pname(uid); const s = document.createElement("span"); s.textContent = phandle(uid) + " · encrypted"; tt.append(b, s); top.appendChild(tt);
  const calls = document.createElement("div"); calls.className = "cacts"; if (contact) callLinks(contact, calls); top.appendChild(calls);
  const list = document.createElement("div"); list.className = "msgs"; list.id = "msgs";
  const f = document.createElement("form"); f.className = "cmt-form chat-in"; f.noValidate = true;
  const inp = document.createElement("input"); inp.maxLength = 1000; inp.placeholder = "Message"; inp.setAttribute("aria-label", "Message");
  const sb = document.createElement("button"); sb.className = "btn primary"; sb.textContent = "Send";
  f.append(inp, sb);
  f.addEventListener("submit", async (e) => {
    e.preventDefault(); const text = inp.value.trim(); if (!text) return;
    if (!mutual(uid)) return toast("This person is no longer a trusted contact.");
    sb.disabled = true;
    try {
      const key = await pairKey(uid); const iv = crypto.getRandomValues(new Uint8Array(12));
      const ct = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, new TextEncoder().encode(text.slice(0, 1000)));
      await D.db.collection("messages").add({ pair: pairId(D.myId, uid), from: D.myId, iv: b64(iv), ct: b64(ct), at: Date.now() });
      inp.value = "";
    } catch (er) { toast("Couldn't send your message. Try again."); }
    sb.disabled = false; inp.focus();
  });
  el.append(top, list, f);
  if (chatUnsub) chatUnsub();
  const plain = new Map();
  chatUnsub = D.db.collection("messages").where("pair", "==", pairId(D.myId, uid)).limit(1000).onSnapshot(async (snap) => {
    const docs = snap.docs.map(d => ({ id: d.id, ...d.data() })).filter(m => typeof m.iv === "string" && typeof m.ct === "string").sort((a, b) => (+a.at || 0) - (+b.at || 0));
    let key; try { key = await pairKey(uid); } catch (e) { return; }
    for (const m of docs) if (!plain.has(m.id)) { try { plain.set(m.id, new TextDecoder().decode(await crypto.subtle.decrypt({ name: "AES-GCM", iv: unb64(m.iv) }, key, unb64(m.ct)))); } catch (e) { plain.set(m.id, null); } }
    const box = $("#msgs"); if (!box || chatWith?.uid !== uid) return;
    box.replaceChildren(...(docs.length ? docs.map(m => {
      const d = document.createElement("div"); d.className = "msg" + (m.from === D.myId ? " me" : "");
      const t = plain.get(m.id); d.textContent = t == null ? "Message couldn't be unlocked" : censor(t, viewerMax());
      const ts = document.createElement("small"); ts.textContent = when(+m.at || 0); d.appendChild(ts); return d;
    }) : [Object.assign(document.createElement("p"), { className: "empty", textContent: "Say hi! Only you two can read these messages." })]));
    box.scrollTop = box.scrollHeight;
  }, () => toast("Couldn't load this chat."));
  focusSoon(inp, 100);
}

/* ---------------- people sheets, creators, more menu, profile helpers ---------------- */
function cleanProfile(x) {
  return { name: String(x?.name || "").slice(0, 40), handle: typeof x?.handle === "string" ? x.handle : "", color: x?.color, bio: typeof x?.bio === "string" ? x.bio.slice(0, 160) : "", createdAt: x?.createdAt,
    chat: !!x?.chat, pubKey: cleanPub(x?.pubKey), contactKeys: Array.isArray(x?.contactKeys) ? x.contactKeys.filter(k => typeof k === "string" && /^[0-9a-f]{64}$/.test(k)).slice(0, 4) : [] };
}
function privateAccount(a) { const { salt, hash, ...rest } = a || {}; return { ...rest, contacts: Array.isArray(rest.contacts) ? rest.contacts : [] }; }
function profileData(over) { const p = D.me || {}; return { name: p.name, handle: p.handle, color: p.color, bio: p.bio || "", createdAt: p.createdAt || Date.now(), chat: !!p.chat, pubKey: p.pubKey || null, contactKeys: p.contactKeys || [], ...over }; }
function openPeople(title, uids) {
  modal.className = "modal sheet"; modal.hidden = false; modal.innerHTML = "";
  modal.onclick = (e) => { if (e.target === modal) modal.hidden = true; };
  const card = document.createElement("div"); card.className = "card";
  const h = document.createElement("h2"); h.textContent = title; card.appendChild(h);
  const uniq = [...new Set(uids)].filter(u => D.profiles[u]);
  if (!uniq.length) { const p = document.createElement("p"); p.textContent = "Nobody here yet."; card.appendChild(p); }
  for (const u of uniq) {
    const r = document.createElement("div"); r.className = "prow"; r.appendChild(avatar(u, 42));
    const t = document.createElement("div"); t.className = "pt"; const b = document.createElement("b"); b.textContent = pname(u); const s = document.createElement("span"); s.textContent = phandle(u) + " · " + plural(followersOf(u), "follower"); t.append(b, s);
    t.onclick = () => { modal.hidden = true; openProfile(u); }; r.appendChild(t);
    if (u !== D.myId) { const fb = followBtn(u); fb.addEventListener("click", () => setTimeout(() => openPeople(title, uids), 50)); r.appendChild(fb); }
    card.appendChild(r);
  }
  const c = document.createElement("button"); c.className = "btn ghost"; c.textContent = "Close"; c.onclick = () => modal.hidden = true; card.appendChild(c);
  modal.appendChild(card);
}
function creatorsInto(parent) {
  const withPosts = new Set(D.videos.map(v => v.authorId));
  const list = Object.keys(D.profiles).filter(u => u !== D.myId && withPosts.has(u) && !isFollowing(u)).sort((a, b) => followersOf(b) - followersOf(a)).slice(0, 12);
  if (!list.length) return;
  const h = document.createElement("h2"); h.className = "sec-h"; h.innerHTML = IC.people; h.append("Creators to follow"); parent.appendChild(h);
  const row = document.createElement("div"); row.className = "shelf";
  for (const u of list) {
    const c = document.createElement("div"); c.className = "ccard"; c.onclick = () => openProfile(u);
    c.appendChild(avatar(u, 64));
    const b = document.createElement("b"); b.textContent = pname(u); const s = document.createElement("span"); s.textContent = phandle(u) + " · " + plural(followersOf(u), "follower");
    c.append(b, s, followBtn(u)); row.appendChild(c);
  }
  parent.appendChild(row);
}
function openMore(v) {
  modal.className = "modal sheet"; modal.hidden = false; modal.onclick = (e) => { if (e.target === modal) modal.hidden = true; };
  modal.innerHTML = `<div class="card" role="dialog" aria-label="More"><h2></h2><div style="display:flex;flex-direction:column;gap:8px" id="moreActs"></div><button class="btn ghost" id="moreClose">Close</button></div>`;
  modal.querySelector("h2").textContent = (typeof v.title === "string" && v.title) || "This Scroll";
  const acts = $("#moreActs");
  const add = (icon, label, fn) => { const b = document.createElement("button"); b.className = "btn"; b.style.justifyContent = "flex-start"; b.innerHTML = icon; b.append(label); b.onclick = fn; acts.appendChild(b); };
  add(IC.share, "Share link", () => { modal.hidden = true; shareLink(v); });
  add(IC.save, "Save to folder", () => openSaveSheet(v));
  add(IC.people, "View " + (phandle(v.authorId) || "creator"), () => { modal.hidden = true; openProfile(v.authorId); });
  if (v.authorId !== D.myId) add(IC.flag, "Report", () => openReport(v));
  $("#moreClose").onclick = () => modal.hidden = true;
}
/* ---------------- birthday + contact fields (sign-up and finish setup) ---------------- */
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
function birthdayFields(p) {
  const y = new Date().getFullYear();
  return `<fieldset class="optin"><legend>Birthday</legend>
    <div class="bday"><select id="${p}M" aria-label="Month"><option value="">Month</option>${MONTHS.map((m, i) => `<option value="${i + 1}">${m}</option>`).join("")}</select>
    <select id="${p}D" aria-label="Day"><option value="">Day</option>${Array.from({ length: 31 }, (_, i) => `<option>${i + 1}</option>`).join("")}</select>
    <select id="${p}Y" aria-label="Year"><option value="">Year</option>${Array.from({ length: 110 }, (_, i) => `<option>${y - i}</option>`).join("")}</select></div>
    <span class="hint">This sets what you can watch and whether you can chat. Only you can see it.</span><span class="agepill" id="${p}Age"></span></fieldset>`;
}
function contactFields(p) {
  return `<fieldset class="optin" id="${p}Contact" hidden><legend>Phone or iMessage email</legend>
    <label for="${p}Phone">Phone number<input id="${p}Phone" type="tel" inputmode="tel" autocomplete="tel" maxlength="30" placeholder="(555) 123-4567"></label>
    <label for="${p}Imsg">iMessage email<input id="${p}Imsg" type="email" inputmode="email" maxlength="120" placeholder="you@icloud.com"></label>
    <span class="hint">Enter at least one. It's how your contacts find you for chats and calls. Only people who have it in their contacts can reach you.</span></fieldset>`;
}
function parentFields(p) {
  return `<fieldset class="optin" id="${p}Parent" hidden><legend>Parent or guardian consent</legend>
    <p class="hint" style="margin:0">Kids under 13 need a parent or guardian's permission to use Reelcut. Parent, please fill this in.</p>
    <label for="${p}PName">Parent or guardian name<input id="${p}PName" maxlength="80" autocomplete="off"></label>
    <label for="${p}PEmail">Parent or guardian email<input id="${p}PEmail" type="email" inputmode="email" maxlength="120" autocomplete="off"></label>
    <label class="radio"><input type="checkbox" id="${p}PAgree"> I'm this child's parent or legal guardian. I've read the <a href="#terms" data-tos>Terms of Service</a> and I agree to them for my child.</label></fieldset>`;
}
function termsField(p) { return `<label class="radio"><input type="checkbox" id="${p}Terms"> I agree to the <a href="#terms" data-tos>Terms of Service</a>.</label>`; }
function readParent(p, age, childEmail) {
  if (age >= 13) return { parent: null };
  const name = $("#" + p + "PName").value.trim(), email = $("#" + p + "PEmail").value.trim().toLowerCase();
  if (!name) return { error: "Kids under 13 need a parent or guardian. Enter the parent's name." };
  if (!EMAIL_RE.test(email)) return { error: "Enter a valid email for the parent or guardian." };
  if (childEmail && email === childEmail) return { error: "The parent's email needs to be different from the child's email." };
  if (!$("#" + p + "PAgree").checked) return { error: "A parent or guardian needs to tick the consent box." };
  return { parent: { name: name.slice(0, 80), email, consentAt: Date.now() } };
}
function readBirthday(p) {
  const m = +$("#" + p + "M").value, d = +$("#" + p + "D").value, y = +$("#" + p + "Y").value;
  if (!m || !d || !y) return { error: "Enter your birthday: month, day and year." };
  const dt = new Date(y, m - 1, d); if (dt.getMonth() !== m - 1 || dt > new Date()) return { error: "That birthday isn't a real date. Check the month and day." };
  const birth = `${y}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`, age = ageFrom(birth);
  if (age > 120) return { error: "Check the year of your birthday." };
  return { birth, age };
}
function readContact(p, age) {
  if (age < 13) return { phone: "", imsg: "" };
  const phone = $("#" + p + "Phone").value.trim(), imsg = $("#" + p + "Imsg").value.trim().toLowerCase();
  if (!phone && !imsg) return { error: "Enter your phone number or your iMessage email so your contacts can find you." };
  if (phone && normPhone(phone).length < 7) return { error: "Enter a phone number with at least 7 digits." };
  if (imsg && !EMAIL_RE.test(imsg)) return { error: "Enter a valid iMessage email, like you@icloud.com." };
  return { phone, imsg };
}
function wireBirthday(p) {
  const upd = () => {
    const r = readBirthday(p), pill = $("#" + p + "Age"), box = $("#" + p + "Contact");
    const pb = $("#" + p + "Parent");
    if (r.error) { pill.textContent = ""; box.hidden = true; if (pb) pb.hidden = true; return; }
    if (pb) pb.hidden = r.age >= 13;
    pill.textContent = r.age < 13 ? "Under 13: all-ages videos, no chats or calls" : r.age < 15 ? "All-ages videos · chats and calls with trusted contacts" : r.age < 18 ? "All-ages and 15+ videos · chats and calls" : "All videos · chats and calls";
    box.hidden = r.age < 13;
  };
  for (const k of ["M", "D", "Y"]) $("#" + p + k).addEventListener("change", upd);
}
function showFinishSetup() {
  const c = authShell(`<form id="finish" novalidate style="display:flex;flex-direction:column;gap:16px">
    <div><h1>One more step</h1><p style="margin-top:8px">Reelcut now asks everyone for their birthday so it can show videos that are right for your age.</p></div>
    ${birthdayFields("fs")}${parentFields("fs")}${contactFields("fs")}
    ${termsField("fs")}
    <div class="err" id="fsErr" hidden></div><button class="btn primary" id="fsBtn">Continue</button></form>`);
  wireBirthday("fs");
  $("#finish").addEventListener("submit", async (e) => {
    e.preventDefault(); const err = $("#fsErr"), btn = $("#fsBtn");
    const bad = (m) => { err.textContent = m; err.hidden = false; btn.disabled = false; };
    const bd = readBirthday("fs"); if (bd.error) return bad(bd.error);
    const pr = readParent("fs", bd.age, D.account?.email); if (pr.error) return bad(pr.error);
    const ct = readContact("fs", bd.age); if (ct.error) return bad(ct.error);
    if (!$("#fsTerms").checked) return bad("Please agree to the Terms of Service to continue.");
    btn.disabled = true;
    try {
      const chatOk = bd.age >= 13, keys = chatOk ? await genChatKeys() : null;
      const upd = { birth: bd.birth, phone: ct.phone, imsg: ct.imsg, priv: keys ? keys.priv : null, contacts: D.account?.contacts || [], termsAt: Date.now(), termsVersion: "1.0", parent: pr.parent };
      await accountRef().update(upd); D.account = { ...D.account, ...upd };
      const data = profileData({ chat: chatOk, pubKey: keys ? keys.pub : null, contactKeys: chatOk ? await contactKeysFor(ct.phone, ct.imsg) : [] });
      await D.db.doc("profiles/" + D.myId).set(data); D.me = data; D.profiles[D.myId] = data;
      enterApp(false, true);
    } catch (er) { bad("Couldn't save. Check your connection and try again."); }
  });
}

/* ---------------- Terms of Service page (built in) ---------------- */
function openTerms(sec) {
  const v = $("#tosView"); v.hidden = false;
  const sc = $("#tosScroll"); sc.scrollTop = 0;
  if (sec) { const el = document.getElementById(sec); if (el) setTimeout(() => el.scrollIntoView(), 30); }
  $("#tosClose").focus();
}
$("#tosClose").onclick = () => { $("#tosView").hidden = true; };
document.addEventListener("keydown", (e) => { if (e.key === "Escape" && !$("#tosView").hidden) $("#tosView").hidden = true; });
document.addEventListener("click", (e) => {
  const a = e.target.closest("a[data-tos]"); if (a) { e.preventDefault(); e.stopPropagation(); openTerms(); return; }
  const t = e.target.closest("#tosView nav.toc a"); if (t) { e.preventDefault(); const el = document.getElementById(t.getAttribute("href").slice(1)); if (el) el.scrollIntoView({ behavior: "smooth" }); }
}, true);
/* ---------------- fit to the screen ----------------
   Measures the visible area (handles phone browser bars, the on-screen keyboard and rotation)
   and tags the page with its size so the layout adapts. */
function fitScreen() {
  const r = document.documentElement, vv = window.visualViewport;
  const w = Math.round(vv ? vv.width : window.innerWidth), h = Math.round(vv ? vv.height : window.innerHeight);
  r.style.setProperty("--vh", h + "px");
  r.dataset.size = w < 360 ? "tiny" : w < 600 ? "phone" : w < 1024 ? "tablet" : "desktop";
  r.dataset.short = h < 560 ? "1" : "";
  r.dataset.compact = h < 740 ? "1" : "";
  r.dataset.orient = w > h ? "land" : "port";
  if (typeof fitCanvas === "function") fitCanvas();
  if (current === "edit") renderTimeline();
}
let fitT = null; const fitSoon = () => { cancelAnimationFrame(fitT); fitT = requestAnimationFrame(fitScreen); };
window.addEventListener("resize", fitSoon);
window.addEventListener("orientationchange", () => setTimeout(fitScreen, 250));
if (window.visualViewport) window.visualViewport.addEventListener("resize", fitSoon);
fitScreen();
/* ---------------- staying signed in + moving to another device ----------------
   The shared online copy syncs by itself. A copy that runs on its own keeps everything on this device,
   so it can save one backup file that holds your account and videos, and open it on another device. */
try { navigator.storage?.persist?.(); } catch (e) { }
const blobToB64 = (b) => new Promise((res) => { const r = new FileReader(); r.onload = () => res(String(r.result).split(",")[1] || ""); r.onerror = () => res(""); r.readAsDataURL(b); });
async function saveBackup(btn) {
  if (!LOCAL) return;
  btn && (btn.disabled = true, btn.textContent = "Packing your videos…");
  try {
    const db = localDb.dump(), blobs = {};
    for (const k of Object.keys(db)) if (k.startsWith("meta/")) delete db[k]; // never carry "who's signed in" to another device
    const ids = new Set();
    for (const [k, v] of Object.entries(db)) if (k.startsWith("videos/") && v) { (Array.isArray(v.parts) ? v.parts : [v.videoId]).forEach(x => x && ids.add(x)); if (v.posterId) ids.add(v.posterId); }
    for (const id of ids) { const b = await localBlobs.get(id); if (b) blobs[id] = { type: b.type, data: await blobToB64(b) }; }
    const file = new Blob([JSON.stringify({ app: "reelcut", version: 1, savedAt: Date.now(), db, blobs })], { type: "application/json" });
    await localCaps.downloads.save({ filename: `reelcut-backup-${new Date().toISOString().slice(0, 10)}.json`, data: file });
    toast(`Backup saved (${(file.size / 1048576).toFixed(1)} MB). Keep it private: it holds your account.`, 4200);
  } catch (e) { toast("Couldn't make the backup. Try again."); }
  btn && (btn.disabled = false, btn.textContent = "Save backup file");
}
function pickBackup() {
  const inp = document.createElement("input"); inp.type = "file"; inp.accept = ".json,application/json";
  inp.onchange = async () => {
    const f = inp.files[0]; if (!f) return;
    try {
      const o = JSON.parse(await f.text());
      if (o?.app !== "reelcut" || typeof o.db !== "object") return toast("That isn't a Reelcut backup file.");
      for (const [id, b] of Object.entries(o.blobs || {})) { if (!SAFE_ID.test(id) || typeof b?.data !== "string") continue; const bin = Uint8Array.from(atob(b.data), c => c.charCodeAt(0)); await localBlobs.put(id, new Blob([bin], { type: b.type || "application/octet-stream" })); }
      localDb.merge(o.db); localDb.flush();
      modal.hidden = true;
      toast(D.me ? "Backup opened. Everything from it is now on this device." : "Backup opened. Sign in with your email and password.", 4200);
      if (!D.me) showSignin("Your backup is on this device now. Sign in with the email and password from your account.");
    } catch (e) { toast("Couldn't open that file. Make sure it's a Reelcut backup."); }
  };
  inp.click();
}
/* ---------------- built-in setup guide for online sharing (shown until REELCUT_ONLINE is filled in) ---------------- */
const REELCUT_SETUP_SQL = `-- Reelcut online sharing setup. Run once: Supabase > SQL Editor > New query > paste all of this > Run.

-- 1. One table holds everything (videos, profiles, likes, comments, follows, chats, folders...).
create table if not exists public.docs (
  path       text primary key,
  col        text not null,
  data       jsonb not null default '{}'::jsonb,
  owner      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  updated_at timestamptz not null default now()
);
create index if not exists docs_col_idx on public.docs (col);
alter table public.docs enable row level security;
alter table public.docs replica identity full;

-- 2. Security rules
-- Signed-in people can read shared things. Private things (your account, birthday, folders) and the
-- email list can only be read by their owner. Chat messages are end-to-end encrypted by the app.
drop policy if exists "docs read" on public.docs;
create policy "docs read" on public.docs for select to authenticated
  using (case when col like 'data/users/%' or col = 'emailList' then owner = auth.uid() else true end);

-- You can only create records as yourself, private records only in your own space,
-- and your profile only at your own id.
drop policy if exists "docs insert" on public.docs;
create policy "docs insert" on public.docs for insert to authenticated
  with check (
    owner = auth.uid()
    and (col not like 'data/users/%' or col = 'data/users/' || auth.uid()::text)
    and (col <> 'profiles' or path = 'profiles/' || auth.uid()::text)
    and (col <> 'emailList' or path = 'emailList/' || auth.uid()::text)
  );

-- You can only change or delete what you created.
drop policy if exists "docs update" on public.docs;
create policy "docs update" on public.docs for update to authenticated
  using (owner = auth.uid()) with check (owner = auth.uid());
drop policy if exists "docs delete" on public.docs;
create policy "docs delete" on public.docs for delete to authenticated
  using (owner = auth.uid());

-- 3. Live updates (new videos, likes and messages show up without reloading)
do $$ begin
  alter publication supabase_realtime add table public.docs;
exception when duplicate_object then null; end $$;

-- 4. Video storage: anyone can watch, signed-in people upload into their own folder only (50 MB per file).
insert into storage.buckets (id, name, public, file_size_limit)
values ('media', 'media', true, 52428800)
on conflict (id) do update set public = true, file_size_limit = 52428800;

drop policy if exists "media upload own" on storage.objects;
create policy "media upload own" on storage.objects for insert to authenticated
  with check (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "media delete own" on storage.objects;
create policy "media delete own" on storage.objects for delete to authenticated
  using (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text);

-- To see who wants emails later, run:
--   select data->>'email' as email, data->>'wantsEmails' as wants_emails from public.docs where col = 'emailList';
`;
function openOnlineSetup() {
  modal.className = "modal"; modal.onclick = (e) => { if (e.target === modal) modal.hidden = true; }; modal.hidden = false;
  modal.innerHTML = `<div class="card" style="max-width:600px" role="dialog" aria-label="Set up online sharing">
    <h2>Set up online sharing</h2>
    <p>Right now this copy of Reelcut keeps videos on this device only. Do this once (about 10 minutes, free) so everyone's videos show up on every phone and computer.</p>
    <ol style="margin:0;padding-left:20px;display:flex;flex-direction:column;gap:8px;font-size:15px;line-height:1.5">
      <li>Go to <b>supabase.com</b>, sign up for free (no card), and click <b>New project</b>. Name it Reelcut, make up a database password, pick the closest region, click Create and wait a minute.</li>
      <li>Open <b>SQL Editor</b> → <b>New query</b>. Tap <b>Copy setup code</b> below, paste it in, and click <b>Run</b>. It should say Success.</li>
      <li>Open <b>Authentication → Sign In / Providers → Email</b> and turn <b>off</b> "Confirm email".</li>
      <li>Open <b>Project Settings → API</b>. Copy the <b>Project URL</b> and the <b>anon public</b> key.</li>
      <li>Paste them in the <b>Connect</b> box at the bottom and tap <b>Test &amp; connect</b>.</li>
    </ol>
    <textarea id="setupSql" readonly style="min-height:160px;font-family:var(--f-mono);font-size:12.5px" aria-label="Setup code"></textarea>
    <div class="row-btns"><button class="btn primary" id="setupCopy">Copy setup code</button></div>
    <div class="ask">
      <b>Connect</b>
      <label for="cnUrl" style="display:flex;flex-direction:column;gap:6px;font-size:14px;font-weight:600">Project URL<input class="field-in" id="cnUrl" placeholder="https://abcd1234.supabase.co" autocapitalize="off" spellcheck="false"></label>
      <label for="cnKey" style="display:flex;flex-direction:column;gap:6px;font-size:14px;font-weight:600">anon public key<input class="field-in" id="cnKey" placeholder="eyJhbGciOi…" autocapitalize="off" spellcheck="false"></label>
      <button class="btn primary" id="cnGo">Test &amp; connect</button>
      <div class="err" id="cnErr" hidden></div>
      <div id="cnDone" hidden style="display:flex;flex-direction:column;gap:10px">
        <p style="color:var(--key);font-weight:600;margin:0">Connected ✓ This device now shares videos online.</p>
        <p style="margin:0">Now save the connected app file and use it everywhere: upload it to your website, and put it in Xcode (replace the old index.html). Everyone who uses that file shares the same videos.</p>
        <button class="btn primary" id="cnSave">Save connected app file (index.html)</button>
        <button class="btn" id="cnReload">Start using it here</button>
      </div>
    </div>
    <button class="btn ghost" id="setupClose">Close</button>
  </div>`;
  const ta = $("#setupSql"); ta.value = REELCUT_SETUP_SQL;
  $("#setupCopy").onclick = () => { try { navigator.clipboard.writeText(REELCUT_SETUP_SQL).then(() => toast("Setup code copied"), () => { ta.focus(); ta.select(); toast("Press Copy on your keyboard to copy it"); }); } catch (e) { ta.focus(); ta.select(); } };
  $("#setupClose").onclick = () => modal.hidden = true;
  let conn = null;
  $("#cnGo").onclick = async () => {
    const url = $("#cnUrl").value.trim().replace(/\/+$/, ""), key = $("#cnKey").value.trim(), err = $("#cnErr"), btn = $("#cnGo");
    const bad = (m) => { err.textContent = m; err.hidden = false; btn.disabled = false; btn.textContent = "Test & connect"; };
    err.hidden = true;
    if (!/^https:\/\/[a-z0-9-]+\.supabase\.(co|in)$/i.test(url)) return bad("The Project URL should look like https://abcd1234.supabase.co");
    if (!/^[A-Za-z0-9._-]{40,}$/.test(key)) return bad("Paste the whole anon public key. It's a long code that usually starts with eyJ.");
    btn.disabled = true; btn.textContent = "Testing…";
    if (!(await loadSupabase())) return bad("Couldn't reach the internet. Check your connection and try again.");
    try {
      const test = window.supabase.createClient(url, key, { auth: { persistSession: false } });
      const { error } = await test.from("docs").select("path").limit(1);
      if (error) {
        if (/relation|does not exist|schema cache|not find/i.test(error.message)) return bad("Connected, but the setup code hasn't been run yet. Do step 2 (Copy setup code → SQL Editor → Run), then try again.");
        if (/api key|jwt|unauthorized|invalid/i.test(error.message)) return bad("That key didn't work. Copy the anon public key again from Project Settings → API.");
        return bad("Supabase said: " + error.message);
      }
    } catch (e) { return bad("Couldn't reach that project. Check the Project URL."); }
    conn = { url, anonKey: key };
    try { localStorage.setItem("reelcut-online", JSON.stringify(conn)); } catch (e) { }
    btn.hidden = true; $("#cnDone").hidden = false;
  };
  $("#cnSave").onclick = async () => {
    if (!conn) return;
    const out = ORIGINAL_HTML
      .replace(/(const REELCUT_ONLINE = \{\s*url: )"[^"]*"/, `$1"${conn.url}"`)
      .replace(/(anonKey: )"[^"]*"(,\s*\/\/ the long)/, `$1"${conn.anonKey}"$2`);
    if (!out.includes(conn.anonKey)) return toast("Couldn't build the file. Try again.");
    try { await localCaps.downloads.save({ filename: "index.html", data: new Blob([out], { type: "text/html" }) }); toast("Saved your connected index.html"); }
    catch (e) { toast("Couldn't save the file: " + (e?.message || "try again")); }
  };
  $("#cnReload").onclick = () => location.reload();
}
/* ---------------- accounts: welcome, create account, sign in ---------------- */
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;
const SESSION_KEY = "reelcut-session";
const getSession = () => { let v = null; try { v = localStorage.getItem(SESSION_KEY); } catch (e) { } if (!v && LOCAL) v = (localDb.dump()["meta/session"] || {}).uid || null; return v; };
const setSession = (v) => { try { v ? localStorage.setItem(SESSION_KEY, v) : localStorage.removeItem(SESSION_KEY); } catch (e) { } if (LOCAL) localDb.doc("meta/session").set({ uid: v || null }); };
const accountRef = () => D.db.collection("data/users/" + D.myId).doc("account"); // private to this person
const hex = (buf) => [...new Uint8Array(buf)].map(b => b.toString(16).padStart(2, "0")).join("");
async function hashPassword(pw, saltHex) {
  const salt = saltHex ? new Uint8Array(saltHex.match(/../g).map(h => parseInt(h, 16))) : crypto.getRandomValues(new Uint8Array(16));
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(pw), "PBKDF2", false, ["deriveBits"]);
  const bits = await crypto.subtle.deriveBits({ name: "PBKDF2", salt, iterations: 150000, hash: "SHA-256" }, key, 256);
  return { salt: hex(salt), hash: hex(bits) };
}
async function saveEmailChoice(email, wants) {
  try { await D.db.doc("emailList/" + D.myId).set({ email, wantsEmails: !!wants, updatedAt: Date.now() }); } catch (e) { }
}
function authShell(inner) {
  modal.hidden = true;
  const a = $("#auth"); a.innerHTML = "";
  const c = document.createElement("div"); c.className = "authcard"; c.innerHTML = inner; a.appendChild(c);
  showTab("auth"); return c;
}
function authMessage(title, text) {
  const c = authShell(""); const h = document.createElement("h1"); h.textContent = title; const p = document.createElement("p"); p.textContent = text; c.append(h, p);
}
function showWelcome() {
  const c = authShell(`
    <div class="welcome-mark">${IC.play}</div>
    <div><h1>Make it. Post it. Watch it blow up.</h1><p style="margin-top:10px">Reelcut is a video editor in your pocket: cuts, sound, text, filters and green screen. Share Videos and Scrolls with everyone.</p></div>
    <button class="btn primary" id="goCreate" type="button">Create account</button>
    <button class="btn" id="goSignin" type="button">Sign in</button>`);
  c.querySelector("#goCreate").onclick = showSignup;
  c.querySelector("#goSignin").onclick = () => showSignin();
  if (LOCAL) { const b = document.createElement("button"); b.type = "button"; b.className = "linkbtn"; b.style.alignSelf = "center"; b.textContent = "Moving from another device? Open your backup file"; b.onclick = pickBackup; c.appendChild(b); }
  if (LOCAL && !onlineConfigured() && location.hash === "#setup") openOnlineSetup(); // hidden: opens only with #setup at the end of the address
}
function pwField(id, label, auto) {
  return `<label for="${id}">${label}<div class="handle-in pw"><input id="${id}" type="password" autocomplete="${auto}" minlength="8"><button type="button" class="showpw" data-for="${id}">Show</button></div></label>`;
}
function wirePw(root) {
  for (const b of root.querySelectorAll(".showpw")) b.onclick = () => { const i = root.querySelector("#" + b.dataset.for); const show = i.type === "password"; i.type = show ? "text" : "password"; b.textContent = show ? "Hide" : "Show"; };
}
function backLink(c) { const b = document.createElement("button"); b.type = "button"; b.className = "linkbtn"; b.textContent = "← Back"; b.onclick = showWelcome; c.prepend(b); }
const newLocalId = () => "u_" + Date.now().toString(36) + Math.random().toString(36).slice(2, 10);
async function findLocalAccount(email) {
  if (!LOCAL) return true;
  const r = await D.db.collection("localAccounts").where("email", "==", email).limit(1).get();
  if (r.empty) return false; D.myId = r.docs[0].id; return true;
}
let signupTok = 0;
async function showSignup() {
  const tok = ++signupTok;
  let existing = null;
  if (!SUPA || D.myId) { try { const s = await accountRef().get(); existing = s.exists ? s.data() : null; } catch (e) { } }
  if (SUPA) existing = null;
  if (tok !== signupTok || $("#signup")) return; // a double tap must not wipe what's already typed
  if (LOCAL && existing) { D.myId = newLocalId(); existing = null; }
  if (existing && existing.email) { showSignin("You already have an account. Sign in with your email and password.", existing.email); return; }
  const pre = D.profiles[D.myId] || null;
  let color = pre?.color && AV_COLORS.includes(pre.color) ? pre.color : AV_COLORS[Math.floor(Math.random() * AV_COLORS.length)];
  const c = authShell(`<form id="signup" novalidate style="display:flex;flex-direction:column;gap:16px">
    <div><h1>Create your account</h1><p style="margin-top:8px">Pick the name people will see on your videos.</p></div>
    <div class="preview-av" id="pvAv"></div>
    <label for="suName">Display name<input id="suName" maxlength="40" autocomplete="nickname" placeholder="Jordan Lee"></label>
    <label for="suHandle">Username<div class="handle-in"><span>@</span><input id="suHandle" maxlength="20" autocapitalize="off" autocomplete="username" spellcheck="false" placeholder="jordanmakes"></div><span class="hint">3–20 letters, numbers, dots or underscores.</span></label>
    <label for="suEmail">Email<input id="suEmail" type="email" inputmode="email" autocomplete="email" maxlength="120" placeholder="you@example.com"></label>
    ${birthdayFields("su")}
    ${parentFields("su")}
    ${contactFields("su")}
    ${pwField("suPw", "Password", "new-password")}
    <span class="hint" style="margin-top:-10px">At least 8 characters.</span>
    <fieldset class="optin"><legend>Do you want emails from Reelcut?</legend>
      <label class="radio"><input type="radio" name="suMail" value="yes"> Yes, send me emails about new videos and updates</label>
      <label class="radio"><input type="radio" name="suMail" value="no"> No, don't send me emails</label>
    </fieldset>
    <div><div style="font-size:13px;font-weight:600;margin-bottom:8px">Profile color</div><div class="colors" id="suColors"></div></div>
    ${termsField("su")}
    <div class="err" id="suErr" hidden></div>
    <button class="btn primary" id="suBtn" type="submit">Create account</button>
    <p style="text-align:center;font-size:13px">Already have an account? <button type="button" class="linkbtn" id="toSignin">Sign in</button></p>
  </form>`);
  backLink(c); wirePw(c);
  const nameI = $("#suName"), handleI = $("#suHandle"), emailI = $("#suEmail"), pwI = $("#suPw"), err = $("#suErr"), btn = $("#suBtn"), cols = $("#suColors");
  if (pre) { nameI.value = pre.name || ""; handleI.value = pre.handle || ""; handleI.dataset.touched = "1"; }
  wireBirthday("su");
  $("#toSignin").onclick = () => showSignin();
  const pv = () => {
    const box = $("#pvAv"); box.innerHTML = "";
    box.appendChild(avatar(null, 44, { name: nameI.value || "?", color }));
    const t = document.createElement("div"); const b = document.createElement("b"); b.textContent = nameI.value.trim() || "Your name";
    const s = document.createElement("span"); s.textContent = "@" + (handleI.value || "username"); t.append(b, s); box.appendChild(t);
    for (const x of cols.children) x.classList.toggle("on", x.dataset.c === color);
  };
  for (const col of AV_COLORS) { const b = document.createElement("button"); b.type = "button"; b.style.background = col; b.dataset.c = col; b.setAttribute("aria-label", "Profile color"); b.onclick = () => { color = col; pv(); }; cols.appendChild(b); }
  handleI.addEventListener("input", () => { handleI.dataset.touched = "1"; handleI.value = handleI.value.toLowerCase().replace(/[^a-z0-9_.]/g, ""); pv(); });
  nameI.addEventListener("input", () => { if (!handleI.dataset.touched) handleI.value = nameI.value.toLowerCase().replace(/[^a-z0-9_.]/g, "").slice(0, 20); pv(); });
  pv();
  $("#signup").addEventListener("submit", async (e) => {
    e.preventDefault(); err.hidden = true;
    const name = nameI.value.trim(), handle = handleI.value.trim(), email = emailI.value.trim().toLowerCase(), pw = pwI.value;
    const mail = c.querySelector('input[name="suMail"]:checked')?.value;
    const bad = (m) => { err.textContent = m; err.hidden = false; btn.disabled = false; btn.textContent = "Create account"; };
    if (!name) return bad("Enter a display name.");
    if (!/^[a-z0-9_.]{3,20}$/.test(handle)) return bad("Usernames are 3–20 characters: letters, numbers, dots or underscores.");
    if (!EMAIL_RE.test(email)) return bad("Enter a valid email address, like you@example.com.");
    if (pw.length < 8) return bad("Your password needs at least 8 characters.");
    const bd = readBirthday("su"); if (bd.error) return bad(bd.error);
    const pr = readParent("su", bd.age, email); if (pr.error) return bad(pr.error);
    const ct = readContact("su", bd.age); if (ct.error) return bad(ct.error);
    if (!mail) return bad("Choose whether you want emails from Reelcut.");
    if (!$("#suTerms").checked) return bad("Please agree to the Terms of Service to create your account.");
    btn.disabled = true; btn.textContent = "Creating…";
    try {
      if (SUPA) { const r = await supaAuth(email, pw, true); if (r.error) return bad(r.error); }
      const taken = await D.db.collection("profiles").where("handle", "==", handle).limit(1).get();
      if (!taken.empty && taken.docs[0].id !== D.myId) return bad(`@${handle} is taken. Try another username.`);
      if (LOCAL) { const dup = await D.db.collection("localAccounts").where("email", "==", email).limit(1).get(); if (!dup.empty) return bad("An account with this email already exists. Sign in instead."); }
      const { salt, hash } = SUPA ? {} : await hashPassword(pw);
      const chatOk = bd.age >= 13, keys = chatOk ? await genChatKeys() : null;
      const acct = { email, wantsEmails: mail === "yes", salt, hash, createdAt: Date.now(), birth: bd.birth, phone: chatOk ? ct.phone : "", imsg: chatOk ? ct.imsg : "", priv: keys ? keys.priv : null, contacts: [], termsAt: Date.now(), termsVersion: "1.0", parent: pr.parent };
      await accountRef().set(acct);
      const data = { name: name.slice(0, 40), handle, color, bio: "", createdAt: pre?.createdAt || Date.now(), chat: chatOk, pubKey: keys ? keys.pub : null, contactKeys: chatOk ? await contactKeysFor(ct.phone, ct.imsg) : [] };
      await D.db.doc("profiles/" + D.myId).set(data);
      await saveEmailChoice(email, mail === "yes");
      if (LOCAL) await D.db.doc("localAccounts/" + D.myId).set({ email });
      D.me = data; D.profiles[D.myId] = data; D.account = privateAccount(acct);
      setSession(D.myId); enterApp(true);
    } catch (er) {
      bad(er?.code === "not_granted" ? "Accounts can't be created on this copy of Reelcut. Ask whoever shared it with you for access." : "Couldn't create your account. Check your connection and try again.");
    }
  });
  focusSoon(nameI);
}
function showSignin(note, prefill) {
  const c = authShell(`<form id="signin" novalidate style="display:flex;flex-direction:column;gap:16px">
    <div><h1>Sign in</h1><p style="margin-top:8px" id="siNote">Welcome back. Enter the email and password you signed up with.</p></div>
    <label for="siEmail">Email<input id="siEmail" type="email" inputmode="email" autocomplete="email" maxlength="120" placeholder="you@example.com"></label>
    ${pwField("siPw", "Password", "current-password")}
    <div class="err" id="siErr" hidden></div>
    <button class="btn primary" id="siBtn" type="submit">Sign in</button>
    <p style="text-align:center;font-size:13px"><button type="button" class="linkbtn" id="toForgot">Forgot password?</button> · <button type="button" class="linkbtn" id="toSignup">Create account</button></p>
  </form>`);
  backLink(c); wirePw(c);
  if (note) $("#siNote").textContent = note;
  if (prefill) $("#siEmail").value = prefill;
  $("#toSignup").onclick = showSignup; $("#toForgot").onclick = showForgot;
  const err = $("#siErr"), btn = $("#siBtn");
  $("#signin").addEventListener("submit", async (e) => {
    e.preventDefault(); err.hidden = true;
    const email = $("#siEmail").value.trim().toLowerCase(), pw = $("#siPw").value;
    const bad = (m) => { err.textContent = m; err.hidden = false; btn.disabled = false; btn.textContent = "Sign in"; };
    if (!EMAIL_RE.test(email) || !pw) return bad("Enter your email and password.");
    btn.disabled = true; btn.textContent = "Signing in…";
    try {
      if (SUPA) {
        const r = await supaAuth(email, pw, false); if (r.error) return bad(r.error);
        const [a, p] = await Promise.all([accountRef().get(), D.db.doc("profiles/" + D.myId).get()]);
        if (!a.exists || !p.exists) return showSignup();
        D.account = privateAccount(a.data()); D.me = cleanProfile(p.data()); D.profiles[D.myId] = D.me;
        return enterApp(false, true);
      }
      if (!(await findLocalAccount(email))) return bad("There's no account with that email yet. Tap Create account to make one.");
      const s = await accountRef().get(); const acc = s.exists ? s.data() : null;
      if (!acc || !acc.hash) return bad("There's no account with that email yet. Tap Create account to make one.");
      const { hash } = await hashPassword(pw, acc.salt);
      if (acc.email !== email || hash !== acc.hash) return bad("That email or password is incorrect.");
      D.account = privateAccount(acc);
      const p = (await D.db.doc("profiles/" + D.myId).get());
      if (!p.exists) return showSignup();
      D.me = cleanProfile(p.data()); D.profiles[D.myId] = D.me;
      setSession(D.myId); enterApp(false, true);
    } catch (er) { bad("Couldn't sign in. Check your connection and try again."); }
  });
  focusSoon(() => prefill ? $("#siPw") : $("#siEmail"));
}
function showForgot() {
  const c = authShell(`<form id="forgot" novalidate style="display:flex;flex-direction:column;gap:16px">
    <div><h1>Reset your password</h1><p style="margin-top:8px">Enter the email on your account and choose a new password.</p></div>
    <label for="fpEmail">Email<input id="fpEmail" type="email" inputmode="email" autocomplete="email" maxlength="120"></label>
    ${pwField("fpPw", "New password", "new-password")}
    <div class="err" id="fpErr" hidden></div>
    <button class="btn primary" id="fpBtn" type="submit">Save new password</button>
  </form>`);
  backLink(c); wirePw(c);
  if (SUPA) { $("#fpPw").closest("label").hidden = true; c.querySelector("p").textContent = "Enter the email on your account and we'll email you a link to choose a new password."; $("#fpBtn").textContent = "Email me a reset link"; }
  const err = $("#fpErr"), btn = $("#fpBtn");
  $("#forgot").addEventListener("submit", async (e) => {
    e.preventDefault(); err.hidden = true;
    const email = $("#fpEmail").value.trim().toLowerCase(), pw = $("#fpPw").value;
    const bad = (m) => { err.textContent = m; err.hidden = false; btn.disabled = false; btn.textContent = SUPA ? "Email me a reset link" : "Save new password"; };
    if (!EMAIL_RE.test(email)) return bad("Enter the email on your account.");
    if (SUPA) {
      btn.disabled = true; btn.textContent = "Sending…";
      const { error } = await sb.auth.resetPasswordForEmail(email).catch(e => ({ error: e }));
      if (error) return bad("Couldn't send the email. Try again in a minute.");
      return showSignin("We emailed you a link to choose a new password. After you change it, sign in here.", email);
    }
    if (pw.length < 8) return bad("Your new password needs at least 8 characters.");
    btn.disabled = true; btn.textContent = "Saving…";
    try {
      if (!(await findLocalAccount(email))) return bad("We couldn't find an account with that email.");
      const s = await accountRef().get(); const acc = s.exists ? s.data() : null;
      if (!acc || acc.email !== email) return bad("We couldn't find an account with that email.");
      const { salt, hash } = await hashPassword(pw);
      await accountRef().update({ salt, hash });
      showSignin("Password changed. Sign in with your new password.", email);
    } catch (er) { bad("Couldn't save your password. Try again."); }
  });
}
function showNewPassword() {
  const c = authShell(`<form id="newpw" novalidate style="display:flex;flex-direction:column;gap:16px">
    <div><h1>Choose a new password</h1><p style="margin-top:8px">Type a new password for your Reelcut account.</p></div>
    ${pwField("npPw", "New password", "new-password")}<div class="err" id="npErr" hidden></div><button class="btn primary" id="npBtn">Save password</button></form>`);
  wirePw(c);
  $("#newpw").addEventListener("submit", async (e) => {
    e.preventDefault(); const pw = $("#npPw").value;
    if (pw.length < 8) { $("#npErr").textContent = "Use at least 8 characters."; $("#npErr").hidden = false; return; }
    const { error } = await sb.auth.updateUser({ password: pw });
    if (error) { $("#npErr").textContent = "Couldn't save it. Open the link from your email again."; $("#npErr").hidden = false; return; }
    await sb.auth.signOut().catch(() => { }); D.myId = null; showSignin("Password changed. Sign in with your new password.");
  });
}
function openAccount() {
  if (!D.me) return;
  modal.className = "modal"; modal.onclick = (e) => { if (e.target === modal) modal.hidden = true; }; modal.hidden = false;
  modal.innerHTML = `<div class="card" role="dialog" aria-label="Your account">
    <div class="preview-av" id="acAv" style="background:var(--panel-2)"></div>
    <div class="acrow"><span>Email</span><b id="acEmail"></b></div>
    <div class="acrow"><span>Birthday</span><b id="acBday"></b></div>
    <div class="acrow" id="acPhoneRow"><span>Phone / iMessage</span><b id="acPhone"></b></div>
    <div class="acrow"><span>Emails from Reelcut</span><button class="switch" id="acMail" role="switch" aria-label="Emails from Reelcut"></button></div>
    <div class="acrow"><span>Dark mode</span><button class="switch" id="acDark" role="switch" aria-label="Dark mode"></button></div>
    <button class="btn ghost" id="acRecs" style="justify-content:flex-start">Start my recommendations fresh</button>
    <div class="row-btns"><button class="btn" id="acProf">Your profile</button><button class="btn" id="acEdit">Edit profile</button></div>
    <div class="sync" id="acSync"></div>
    <a class="linkbtn" href="#terms" data-tos style="text-decoration:none">Read the Terms of Service</a>
    <div class="row-btns"><button class="btn danger" id="acOut">Sign out</button><button class="btn ghost" id="acClose">Close</button></div>
  </div>`;
  const box = $("#acAv"); box.appendChild(avatar(D.myId, 48, D.me));
  const t = document.createElement("div"); const b = document.createElement("b"); b.textContent = D.me.name; const s = document.createElement("span"); s.textContent = "@" + D.me.handle + " · " + plural(followersOf(D.myId), "follower"); t.append(b, s); box.appendChild(t);
  $("#acEmail").textContent = D.account?.email || "—";
  const sy = $("#acSync");
  if (!LOCAL) sy.innerHTML = "<div><b>Sync is on ✓</b><span>Your account, videos, folders and chats are the same on every phone, tablet and computer where you open Reelcut and sign in.</span></div>";
  else {
    const homeApp = window.navigator.standalone === true || (window.matchMedia && matchMedia("(display-mode: standalone)").matches);
    sy.innerHTML = "<div style='flex:1'><b>Saved on this device</b><span>Your account and videos stay here after you close Reelcut. " + (homeApp ? "This home-screen app keeps its own copy, separate from the Safari website (that's how iPhones work). " : "") + "To use them in another place, save a backup file here and open it there.</span><div class='row-btns' style='margin-top:10px'><button class='btn' id='bkSave'>Save backup file</button><button class='btn' id='bkOpen'>Open backup file</button></div></div>";
    $("#bkSave").onclick = (e) => saveBackup(e.currentTarget); $("#bkOpen").onclick = pickBackup;
  }
  const ag = myAge(); $("#acBday").textContent = D.account?.birth ? new Date(D.account.birth + "T12:00").toLocaleDateString(undefined, { month: "long", day: "numeric", year: "numeric" }) + ` · sees ${viewerMax() === 18 ? "all ratings" : viewerMax() === 15 ? "All ages + 15+" : "All ages only"}` : "—";
  $("#acPhone").textContent = [D.account?.phone, D.account?.imsg].filter(Boolean).join(" · ") || "—"; $("#acPhoneRow").hidden = (ag ?? 0) < 13;
  const sw = $("#acMail"); sw.setAttribute("aria-checked", String(!!D.account?.wantsEmails));
  sw.onclick = async () => {
    const v = !(D.account?.wantsEmails); sw.setAttribute("aria-checked", String(v));
    try { await accountRef().update({ wantsEmails: v }); D.account.wantsEmails = v; await saveEmailChoice(D.account.email, v); toast(v ? "You'll get emails from Reelcut" : "Emails turned off"); }
    catch (e) { sw.setAttribute("aria-checked", String(!v)); toast("Couldn't save that change"); }
  };
  const dk = $("#acDark"); dk.setAttribute("aria-checked", String(rootEl.getAttribute("data-mode") !== "light"));
  dk.onclick = () => { const d = rootEl.getAttribute("data-mode") === "light"; setMode(d ? "dark" : "light"); dk.setAttribute("aria-checked", String(d)); };
  $("#acProf").onclick = () => { modal.hidden = true; myVideos().length ? showTab("mine") : (profileId = D.myId, showTab("profile")); };
  $("#acEdit").onclick = openEditProfile;
  $("#acRecs").onclick = () => { modal.hidden = true; resetRecs(); };
  $("#acOut").onclick = () => { modal.hidden = true; setSession(null); pause(); D.me = null; if (SUPA) { sb.auth.signOut().catch(() => { }); D.myId = null; } showWelcome(); toast("Signed out"); };
  $("#acClose").onclick = () => modal.hidden = true;
}
$("#meChip").onclick = openAccount;

/* ---------------- live data ---------------- */
let subsStarted = false, pendingOpen = null, rrT = null;
function rerenderAll() {
  applyAgeFilter(); updateChrome(); renderHome(); renderMine(); renderWatch(); renderProfilePage(); renderChats(); renderLibrary(); refreshSaveSheet();
  if (current === "scrolls" || reelNodes.size) renderFeed();
  if (commentsFor && !modal.hidden) { const v = D.videos.find(x => x.id === commentsFor); const box = $("#sheetCmts"); if (v && box) renderComments(box, v); }
}
const scheduleRerender = () => { clearTimeout(rrT); rrT = setTimeout(rerenderAll, 30); };
function tryPendingOpen() {
  if (!pendingOpen) return; const v = D.videos.find(x => x.id === pendingOpen); if (!v) return;
  pendingOpen = null; openVideo(v);
}
function startSubs() {
  if (subsStarted) return; subsStarted = true;
  D.db.collection("videos").orderBy("createdAt", "desc").limit(300).onSnapshot((snap) => {
    D.allVideos = snap.docs.map(d => ({ id: d.id, ...d.data() })).filter(d => typeof d.videoId === "string" && SAFE_ID.test(d.videoId));
    applyAgeFilter(); D.loaded = true; scheduleRerender(); tryPendingOpen();
  }, () => toast("Couldn't load videos. Reopen the app to try again."));
  D.db.collection("profiles").limit(2000).onSnapshot((snap) => {
    const m = {}; for (const d of snap.docs) { const x = d.data(); if (x && typeof x.name === "string") m[d.id] = cleanProfile(x); }
    D.profiles = m; if (m[D.myId] && D.me) D.me = m[D.myId]; scheduleRerender(); syncTrust();
  }, () => { });
  D.db.collection("reports").limit(10000).onSnapshot((snap) => {
    const m = new Map();
    for (const d of snap.docs) { const x = d.data(); if (!x || typeof x.videoId !== "string") continue; const r = m.get(x.videoId) || { n15: 0, n18: 0, owner: 0 }; if (+x.level === 18) r.n18++; else r.n15++; m.set(x.videoId, r); }
    D.reports = m; scheduleRerender();
  }, () => { });
  D.db.collection("trust").limit(10000).onSnapshot((snap) => {
    D.trust = snap.docs.map(d => d.data()).filter(x => x && typeof x.from === "string" && typeof x.to === "string").map(x => ({ from: x.from, to: x.to }));
    scheduleRerender();
  }, () => { });
  D.db.collection("likes").limit(10000).onSnapshot((snap) => {
    const m = new Map();
    for (const d of snap.docs) { const x = d.data(); if (!x || typeof x.videoId !== "string" || typeof x.userId !== "string") continue; if (!m.has(x.videoId)) m.set(x.videoId, new Set()); m.get(x.videoId).add(x.userId); }
    D.likes = m; scheduleRerender();
  }, () => { });
  D.db.collection("follows").limit(10000).onSnapshot((snap) => {
    D.follows = snap.docs.map(d => d.data()).filter(x => x && typeof x.from === "string" && typeof x.to === "string").map(x => ({ from: x.from, to: x.to }));
    scheduleRerender();
  }, () => { });
  D.db.collection("views").limit(20000).onSnapshot((snap) => {
    const m = new Map(), mine = new Set();
    for (const d of snap.docs) { const x = d.data(); if (!x || typeof x.videoId !== "string") continue; m.set(x.videoId, (m.get(x.videoId) || 0) + 1); if (x.userId === D.myId) mine.add(x.videoId); }
    D.views = m; for (const id of D.myViews) mine.add(id); D.myViews = mine; scheduleRerender();
  }, () => { });
  D.db.collection("comments").orderBy("createdAt", "desc").limit(5000).onSnapshot((snap) => {
    const m = new Map();
    for (const d of snap.docs) { const x = d.data(); if (!x || typeof x.videoId !== "string" || typeof x.text !== "string") continue; if (!m.has(x.videoId)) m.set(x.videoId, []); m.get(x.videoId).push({ id: d.id, videoId: x.videoId, authorId: x.authorId, text: x.text.slice(0, 500), createdAt: +x.createdAt || 0 }); }
    D.comments = m; scheduleRerender();
  }, () => { });
}
function readLink() { if (location.hash === "#terms") return openTerms(); const m = /^#v-([A-Za-z0-9_-]+)$/.exec(location.hash || ""); if (m) { pendingOpen = m[1]; if (D.loaded) tryPendingOpen(); } }
window.addEventListener("hashchange", () => { if (location.hash === "#setup" && LOCAL && !onlineConfigured()) return openOnlineSetup(); if (D.me) readLink(); });
function enterApp(fresh, signedIn) {
  if (!D.account?.birth) return showFinishSetup();
  startSubs(); startLib(); updateChrome();
  showTab("home");
  readLink();
  if (fresh) toast(`Welcome to Reelcut, ${D.me.name.split(" ")[0]}!`);
  else if (signedIn) toast(`Welcome back, ${D.me.name.split(" ")[0]}`);
}
async function boot() {
  buildTools();
  $("#playBtn").innerHTML = ICON.play;
  $("#undoBtn").disabled = true;
  addTrack("video", true); addTrack("video", true); addTrack("audio", true);
  S.t = 0;
  renderAll();
  requestAnimationFrame(loop);
  if (document.fonts) for (const f of ['800 40px "Bricolage Grotesque"', '600 40px Inter', '40px "Bebas Neue"', '40px Pacifico', '500 40px "JetBrains Mono"']) document.fonts.load(f).then(() => { dirty = true; }).catch(() => { });
  window.addEventListener("resize", () => { if (current === "edit") renderTimeline(); });

  const offline = () => authMessage("Reelcut can't connect", "We couldn't reach the Reelcut servers. Check your internet connection and open the app again.");
  const slow = setTimeout(() => authMessage("Still connecting…", "Reelcut is taking longer than usual to start. This screen will update when it connects."), 10000);
  let [db, user] = await Promise.all([use("db"), use("user")]);
  if ((!db || !user) && onlineConfigured()) {
    if (!(await loadSupabase())) { clearTimeout(slow); return authMessage("Reelcut can't connect", "Reelcut needs the internet to load your account and videos. Check your connection, then close and reopen the app."); }
    SUPA = true; sb = window.supabase.createClient(REELCUT_ONLINE.url, REELCUT_ONLINE.anonKey, { auth: { persistSession: true, autoRefreshToken: true, storageKey: "reelcut-auth" } });
    db = supaCaps.db; user = supaCaps.user;
    try { const { data } = await sb.auth.getSession(); D.myId = data?.session?.user?.id || null; } catch (e) { }
    try { sb.auth.onAuthStateChange((ev) => { if (ev === "PASSWORD_RECOVERY") showNewPassword(); }); } catch (e) { }
  }
  if (!db || !user) {
    LOCAL = true; db = localCaps.db; user = localCaps.user;
    if (NATIVE) { const r = await nativeStore({ op: "get", id: "reelcut__db" }).catch(() => null); if (r && typeof r.data === "string") { try { localDb.merge(JSON.parse(decodeURIComponent(escape(atob(r.data)))), true); } catch (e) { } } }
  }
  D.db = db; D.user = user;
  try { if (!SUPA) D.myId = LOCAL ? (getSession() || localUid()) : await user.id(); D.isOwner = !!(await user.isOwner()); } catch (e) { }
  if (!D.myId) { clearTimeout(slow); return SUPA ? showWelcome() : offline(); }
  let acc = null, prof = null;
  try {
    const [a, p] = await Promise.all([accountRef().get(), db.doc("profiles/" + D.myId).get()]);
    acc = a.exists ? a.data() : null; prof = p.exists ? p.data() : null;
  } catch (e) { clearTimeout(slow); return offline(); }
  clearTimeout(slow);
  if (prof) D.profiles[D.myId] = cleanProfile(prof);
  if (SUPA) { // signed in online already: stays signed in
    if (acc && prof) { D.me = cleanProfile(prof); D.account = privateAccount(acc); enterApp(false); }
    else showSignup();
    return;
  }
  if (acc && acc.hash && prof && getSession() === D.myId) {
    D.me = cleanProfile(prof); D.account = privateAccount(acc);
    enterApp(false);
  } else showWelcome();
}
boot();
})();
</script>
"""##
