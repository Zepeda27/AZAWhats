import Foundation
import SwiftUI
import Translation
import UIKit
import _Translation_SwiftUI

// =====================================================================
// AZAWhats — Puente con el traductor del iPhone (iOS 18 o más)
// Apple solo lo ofrece en Swift. Traduce en el teléfono; si falta un idioma,
// iOS mismo pregunta si lo descarga. Lo demás está en AZATranslator.m.
// =====================================================================

@available(iOS 18.0, *)
private struct AZARun: View {
    let text: String
    let how: TranslationSession.Configuration
    let done: (String?, String?) -> Void
    var body: some View {
        Color.clear.translationTask(how) { session in
            var out: String?, bad: String?
            do { out = try await session.translate(text).targetText } catch { bad = String(reflecting: error) }
            let o = out, b = bad
            await MainActor.run { done(o, b) }
        }
    }
}

@objc(AZATranslateBridge) public final class AZATranslateBridge: NSObject {
    private static var last: UIViewController?

    @objc public static func available() -> Bool {
        if #available(iOS 18.0, *) { return true }
        return false
    }
    // Hilo principal. done(texto, nil) o done(nil, qué pasó)
    @objc(translate:from:to:in:done:)
    public static func translate(_ text: String, from: String?, to: String, in host: UIViewController, done: @escaping (String?, String?) -> Void) {
        guard #available(iOS 18.0, *) else { done(nil, "ios"); return }
        clear()
        let how = TranslationSession.Configuration(source: from.map { Locale.Language(identifier: $0) }, target: Locale.Language(identifier: to))
        weak var mine: UIViewController?
        let vc = UIHostingController(rootView: AZARun(text: text, how: how) { out, bad in
            if let m = mine, m === last { clear() }
            done(out, bad)
        })
        mine = vc
        last = vc
        vc.view.backgroundColor = .clear
        vc.view.isUserInteractionEnabled = false
        vc.view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        host.addChild(vc)
        host.view.addSubview(vc.view)
        vc.didMove(toParent: host)
    }
    private static func clear() {
        guard let v = last else { return }
        last = nil
        v.willMove(toParent: nil)
        v.view.removeFromSuperview()
        v.removeFromParent()
    }
}
