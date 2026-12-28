import SwiftUI
import WebKit
import Combine

// MARK: - 阅读主题

struct ReaderColors {
    let bg: String
    let fg: String
    let sub: String
}

struct ReaderThemeDef: Identifiable {
    let id: String
    let name: String
    let bg: String
    let fg: String
    let sub: String

    var colors: ReaderColors { ReaderColors(bg: bg, fg: fg, sub: sub) }
    var isDark: Bool { hexLuminance(bg) < 0.45 }
}

func hexLuminance(_ hex: String) -> Double {
    let h = hex.replacingOccurrences(of: "#", with: "")
    guard h.count == 6, let v = Int(h, radix: 16) else { return 1 }
    let r = Double((v >> 16) & 0xFF) / 255.0
    let g = Double((v >> 8) & 0xFF) / 255.0
    let b = Double(v & 0xFF) / 255.0
    return 0.299 * r + 0.587 * g + 0.114 * b
}

let readerThemeDefs: [ReaderThemeDef] = [
    ReaderThemeDef(id: "paper", name: "纸白", bg: "#faf7f0", fg: "#2e2a24", sub: "#8c8375"),
    ReaderThemeDef(id: "sepia", name: "羊皮", bg: "#f4ecd8", fg: "#4b3b28", sub: "#8a765c"),
    ReaderThemeDef(id: "green", name: "墨绿", bg: "#dce8d4", fg: "#2c3a2a", sub: "#6b7a68"),
    ReaderThemeDef(id: "night", name: "深夜", bg: "#141414", fg: "#b9b3a6", sub: "#6e6a60"),
    ReaderThemeDef(id: "pink", name: "樱粉", bg: "#f6e7e4", fg: "#4a3130", sub: "#9a7b78"),
    ReaderThemeDef(id: "blue", name: "雾蓝", bg: "#e3edf5", fg: "#263747", sub: "#6d8396"),
    ReaderThemeDef(id: "yellow", name: "护眼", bg: "#f9f0c8", fg: "#4d4423", sub: "#978f6a"),
    ReaderThemeDef(id: "gray", name: "灰阶", bg: "#e9e9e9", fg: "#333333", sub: "#7a7a7a"),
    ReaderThemeDef(id: "black", name: "纯黑", bg: "#000000", fg: "#9c9c9c", sub: "#5f5f5f"),
    ReaderThemeDef(id: "brown", name: "咖啡", bg: "#2b2118", fg: "#c9b79a", sub: "#82705a")
]

func readerThemeDef(_ id: String) -> ReaderThemeDef {
    readerThemeDefs.first(where: { $0.id == id }) ?? readerThemeDefs[0]
}

func readerColors(_ name: String) -> ReaderColors {
    readerThemeDef(name).colors
}

// MARK: - 翻页方式 / 字体 / 点击区域

struct ReaderTurnModeDef: Identifiable {
    let id: String
    let name: String
    let icon: String
}

let readerTurnModes: [ReaderTurnModeDef] = [
    ReaderTurnModeDef(id: "scroll", name: "滚动", icon: "arrow.up.arrow.down"),
    ReaderTurnModeDef(id: "slide", name: "滑动", icon: "arrow.left.arrow.right"),
    ReaderTurnModeDef(id: "cover", name: "覆盖", icon: "square.on.square"),
    ReaderTurnModeDef(id: "curl", name: "仿真", icon: "book"),
    ReaderTurnModeDef(id: "none", name: "无动画", icon: "bolt.slash")
]

struct ReaderFontDef: Identifiable {
    let id: String
    let name: String
    let css: String
}

let readerFontDefs: [ReaderFontDef] = [
    ReaderFontDef(id: "system", name: "系统", css: "-apple-system,\"PingFang SC\",\"Hiragino Sans GB\",sans-serif"),
    ReaderFontDef(id: "songti", name: "宋体", css: "\"Songti SC\",\"STSong\",\"Noto Serif CJK SC\",serif"),
    ReaderFontDef(id: "kaiti", name: "楷体", css: "\"Kaiti SC\",\"STKaiti\",\"Songti SC\",serif"),
    ReaderFontDef(id: "yuanti", name: "圆体", css: "\"Yuanti SC\",\"PingFang SC\",sans-serif")
]

func readerFontName(_ id: String) -> String {
    readerFontDefs.first(where: { $0.id == id })?.name ?? "系统"
}

struct ReaderTapActionDef: Identifiable {
    let id: String
    let name: String
}

let readerTapActions: [ReaderTapActionDef] = [
    ReaderTapActionDef(id: "prevPage", name: "上一页"),
    ReaderTapActionDef(id: "nextPage", name: "下一页"),
    ReaderTapActionDef(id: "menu", name: "菜单"),
    ReaderTapActionDef(id: "prevChapter", name: "上一章"),
    ReaderTapActionDef(id: "nextChapter", name: "下一章"),
    ReaderTapActionDef(id: "none", name: "无操作")
]

func readerTapActionName(_ id: String) -> String {
    readerTapActions.first(where: { $0.id == id })?.name ?? "菜单"
}

// MARK: - 阅读样式与 HTML 生成

struct ReaderStyle {
    let fontSize: Int
    let lineHeight: Double
    let paraSpacing: Double
    let indent: Double
    let letterSpacing: Double
    let bold: Bool
    let fontCSS: String
    let colors: ReaderColors
}

func buildReaderHTML(title: String, content: String, style: ReaderStyle, mode: String, restorePage: Int, progress: Double, anim: Double) -> String {
    let isHTML = content.contains("<") && content.contains(">")
    var bodyHTML = ""
    if isHTML {
        bodyHTML = content
    } else {
        var parts: [String] = []
        for raw in content.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            parts.append("<p>" + Net.escapeHTML(line) + "</p>")
        }
        bodyHTML = parts.joined(separator: "\n")
    }
    let fontSize = max(12, min(30, style.fontSize))
    let lineHeight = max(1.1, min(3.2, style.lineHeight))
    let para = max(0, min(3, style.paraSpacing))
    let indent = max(0, min(4, style.indent))
    let spacing = max(0, min(4, style.letterSpacing))
    let weight = style.bold ? "700" : "400"
    let colors = style.colors

    let typo = """
    h1.chapter-title{font-size:\(fontSize + 4)px;font-weight:700;margin:4px 0 1.1em;line-height:1.4;text-align:left;color:\(colors.fg);}
    p{margin:0 0 \(para)em;text-indent:\(indent)em;text-align:justify;}
    .epub{padding:0;}
    .epub p{text-indent:\(indent)em;margin:0 0 \(para)em;}
    .epub img{max-width:100%;max-height:92vh;height:auto;}
    .epub h1,.epub h2,.epub h3{line-height:1.4;margin:0.9em 0 0.5em;font-weight:700;}
    .epub blockquote{margin:0.8em 0;padding:0.2em 0.8em;border-left:3px solid \(colors.sub);color:\(colors.sub);}
    hr{border:none;height:1px;background:\(colors.sub);opacity:0.25;margin:1.2em 0;}
    a{color:\(colors.fg);}
    """

    let chapterHTML = """
    <h1 class="chapter-title">\(Net.escapeHTML(title))</h1>
    <div class="\(isHTML ? "epub" : "txt")">\(bodyHTML)</div>
    """

    if mode == "scroll" {
        let css = """
        html,body{margin:0;padding:0;background:\(colors.bg);color:\(colors.fg);-webkit-text-size-adjust:none;}
        body{font-family:\(style.fontCSS);font-size:\(fontSize)px;line-height:\(lineHeight);font-weight:\(weight);letter-spacing:\(spacing)px;padding:54px 22px 100px;word-wrap:break-word;overflow-wrap:break-word;}
        \(typo)
        """
        let js = readerScrollJS(progress: progress, anim: anim)
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <style>\(css)</style></head>
        <body class="scroll">
        \(chapterHTML)
        <script>\(js)</script>
        </body></html>
        """
    }

    let css = """
    html,body{margin:0;padding:0;height:100%;overflow:hidden;background:\(colors.bg);color:\(colors.fg);-webkit-text-size-adjust:none;-webkit-user-select:none;}
    #vp{position:fixed;left:0;top:0;right:0;bottom:0;overflow:hidden;background:\(colors.bg);perspective:1600px;}
    #mover{position:absolute;left:0;top:0;width:100%;height:100%;background:\(colors.bg);z-index:2;}
    .strip{position:absolute;left:0;top:0;width:100%;height:100%;background:\(colors.bg);will-change:transform;}
    .content{position:absolute;box-sizing:border-box;overflow:visible;column-fill:auto;font-family:\(style.fontCSS);font-size:\(fontSize)px;line-height:\(lineHeight);font-weight:\(weight);letter-spacing:\(spacing)px;word-wrap:break-word;overflow-wrap:break-word;}
    \(typo)
    """
    let js = readerPagedJS(mode: mode, restorePage: restorePage, progress: progress, anim: anim)
    return """
    <!DOCTYPE html>
    <html><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
    <style>\(css)</style></head>
    <body class="paged">
    <div id="vp">
    <div id="mover">
    <div id="strip" class="strip">
    <div id="content" class="content">
    \(chapterHTML)
    </div>
    </div>
    </div>
    </div>
    <script>\(js)</script>
    </body></html>
    """
}

private func readerScrollJS(progress: Double, anim: Double) -> String {
    let prog = String(format: "%.4f", progress)
    let animStr = String(format: "%.2f", anim)
    return """
    (function(){
      var prog = \(prog);
      var animSec = \(animStr);
      function post(o){ try{ window.webkit.messageHandlers.reader.postMessage(o); }catch(e){} }
      function docEl(){ return document.documentElement; }
      function curY(){ return window.scrollY || docEl().scrollTop || 0; }
      function restore(){
        try {
          if (prog > 0 && !window.__orbisRestored) {
            var maxY = Math.max(0, docEl().scrollHeight - window.innerHeight);
            if (maxY > 40) { window.__orbisRestored = true; window.scrollTo(0, Math.round(prog * maxY)); }
          }
        } catch(e){}
      }
      function animateTo(target){
        var startY = curY();
        var delta = target - startY;
        if (Math.abs(delta) < 1) { window.scrollTo(0, target); return; }
        var durMs = Math.max(120, Math.round(animSec * 1000));
        var t0 = Date.now();
        function step(){
          var k = Math.min(1, (Date.now() - t0) / durMs);
          var e = 1 - Math.pow(1 - k, 3);
          window.scrollTo(0, startY + delta * e);
          if (k < 1) { setTimeout(step, 16); }
        }
        step();
      }
      function scrollPage(dir){
        var y = curY();
        var vh = window.innerHeight;
        var maxY = Math.max(0, docEl().scrollHeight - vh);
        if (dir > 0) {
          if (y >= maxY - 6) { post({type:'atEnd'}); return; }
          animateTo(Math.min(maxY, y + Math.max(120, vh - 90)));
        } else {
          if (y <= 6) { post({type:'atStart'}); return; }
          animateTo(Math.max(0, y - Math.max(120, vh - 90)));
        }
      }
      window.readerTurn = scrollPage;
      window.readerScrollPage = scrollPage;
      restore();
      window.addEventListener('load', function(){ restore(); setTimeout(restore, 80); });
      post({type:'ready', mode:'scroll'});
    })();
    """
}

private func readerPagedJS(mode: String, restorePage: Int, progress: Double, anim: Double) -> String {
    let animStr = String(format: "%.2f", anim)
    let progStr = String(format: "%.4f", progress)
    return """
    (function(){
      var CFG = {mode:"\(mode)", anim:\(animStr), progress:\(progStr), restore:\(restorePage)};
      var vp = document.getElementById('vp');
      var mover = document.getElementById('mover');
      var strip = document.getElementById('strip');
      var content = document.getElementById('content');
      var W = 0, H = 0, M = 22, GAP = 44, pageW = 0, page = 0, pages = 1, busy = false, timer = null;
      function post(o){ try{ window.webkit.messageHandlers.reader.postMessage(o); }catch(e){} }
      function clamp(v, a, b){ return Math.max(a, Math.min(b, v)); }
      function dur(){ return Math.max(80, Math.round(CFG.anim * 1000)); }
      function setX(p){ strip.style.transform = 'translateX(' + (-p * W) + 'px)'; }
      function report(){ post({type:'page', page:page, pages:pages}); }
      function layout(resize){
        var prevRatio = pages > 1 ? page / (pages - 1) : 0;
        W = window.innerWidth; H = window.innerHeight;
        M = Math.max(18, Math.round(W * 0.055)); GAP = M * 2; pageW = W - M * 2;
        var top = 54, bottom = 44;
        var sh = Math.max(100, H - top - bottom);
        content.style.width = pageW + 'px';
        content.style.height = sh + 'px';
        content.style.left = M + 'px';
        content.style.top = top + 'px';
        content.style.columnWidth = pageW + 'px';
        content.style.columnGap = GAP + 'px';
        var sw = content.scrollWidth;
        pages = Math.max(1, Math.round((sw + GAP) / (pageW + GAP)));
        if (resize) {
          page = Math.round(prevRatio * (pages - 1));
        } else {
          if (CFG.restore >= 0) { page = CFG.restore; }
          else if (CFG.progress > 0) { page = Math.round(CFG.progress * (pages - 1)); }
          else { page = 0; }
        }
        page = clamp(page, 0, pages - 1);
        strip.style.transition = 'none';
        setX(page);
        report();
      }
      function finish(){ busy = false; }
      function cleanClone(el){ if (el && el.parentNode) { el.parentNode.removeChild(el); } }
      function makeClone(){
        var c = strip.cloneNode(true);
        c.removeAttribute('id');
        c.style.zIndex = '3';
        c.style.pointerEvents = 'none';
        return c;
      }
      function turn(dir){
        if (busy) { return; }
        var q = page + dir;
        if (q < 0) { post({type:'atStart'}); return; }
        if (q >= pages) { post({type:'atEnd'}); return; }
        var m = CFG.mode;
        if (m === 'none') {
          page = q; strip.style.transition = 'none'; setX(q); report(); return;
        }
        if (m === 'slide') {
          busy = true;
          strip.style.transition = 'transform ' + CFG.anim + 's cubic-bezier(.25,.8,.35,1)';
          page = q; setX(q); report();
          clearTimeout(timer);
          timer = setTimeout(function(){ strip.style.transition = 'none'; finish(); }, dur() + 40);
          return;
        }
        busy = true;
        if (m === 'cover') {
          if (dir > 0) {
            var under = makeClone();
            under.style.zIndex = '1';
            under.style.transform = 'translateX(' + (-page * W) + 'px)';
            vp.appendChild(under);
            mover.style.zIndex = '2';
            strip.style.transition = 'none';
            strip.style.transform = 'translateX(' + (-q * W) + 'px)';
            mover.style.transition = 'none';
            mover.style.transform = 'translateX(' + W + 'px)';
            void mover.offsetWidth;
            mover.style.transition = 'transform ' + CFG.anim + 's cubic-bezier(.22,.61,.36,1)';
            mover.style.transform = 'translateX(0px)';
            page = q; report();
            clearTimeout(timer);
            timer = setTimeout(function(){
              mover.style.transition = 'none';
              mover.style.transform = '';
              cleanClone(under);
              finish();
            }, dur() + 40);
          } else {
            var over = makeClone();
            vp.appendChild(over);
            strip.style.transition = 'none';
            strip.style.transform = 'translateX(' + (-q * W) + 'px)';
            void over.offsetWidth;
            over.style.transition = 'transform ' + CFG.anim + 's cubic-bezier(.25,.8,.35,1)';
            over.style.transform = 'translateX(' + (-page * W + W) + 'px)';
            page = q; report();
            clearTimeout(timer);
            timer = setTimeout(function(){
              cleanClone(over);
              finish();
            }, dur() + 40);
          }
        } else if (m === 'curl') {
          if (dir > 0) {
            var under2 = makeClone();
            under2.style.zIndex = '1';
            under2.style.transform = 'translateX(' + (-page * W) + 'px)';
            vp.appendChild(under2);
            mover.style.zIndex = '2';
            mover.style.transformOrigin = '0% 50%';
            strip.style.transition = 'none';
            strip.style.transform = 'translateX(' + (-q * W) + 'px)';
            mover.style.transition = 'none';
            mover.style.transform = 'translateX(' + W + 'px) rotateY(-65deg)';
            void mover.offsetWidth;
            mover.style.transition = 'transform ' + CFG.anim + 's cubic-bezier(.22,.61,.36,1)';
            mover.style.transform = 'translateX(0px) rotateY(0deg)';
            page = q; report();
            clearTimeout(timer);
            timer = setTimeout(function(){
              mover.style.transition = 'none';
              mover.style.transform = '';
              mover.style.transformOrigin = '';
              cleanClone(under2);
              finish();
            }, dur() + 40);
          } else {
            var over2 = makeClone();
            over2.style.transformOrigin = '100% 50%';
            vp.appendChild(over2);
            strip.style.transition = 'none';
            strip.style.transform = 'translateX(' + (-q * W) + 'px)';
            void over2.offsetWidth;
            over2.style.transition = 'transform ' + CFG.anim + 's cubic-bezier(.25,.8,.35,1)';
            over2.style.transform = 'translateX(' + (-page * W + W) + 'px) rotateY(65deg)';
            page = q; report();
            clearTimeout(timer);
            timer = setTimeout(function(){
              cleanClone(over2);
              finish();
            }, dur() + 40);
          }
        }
      }
      function jump(p){
        if (busy) { return; }
        p = clamp(Math.round(p), 0, pages - 1);
        page = p; strip.style.transition = 'none'; setX(p); report();
      }
      window.readerTurn = turn;
      window.readerJump = jump;
      window.readerScrollPage = function(){};
      layout(false);
      window.addEventListener('resize', function(){ layout(true); });
      window.addEventListener('load', function(){
        setTimeout(function(){ layout(true); post({type:'ready', page:page, pages:pages}); }, 60);
      });
      post({type:'ready', page:page, pages:pages});
    })();
    """
}

// MARK: - WKWebView 阅读视图

struct ReaderWebView: UIViewRepresentable {
    let html: String
    let paged: Bool
    let command: String
    let onTap: (CGFloat) -> Void
    let onSwipe: (Int) -> Void
    let onProgress: (Double) -> Void
    let onEvent: ([String: Any]) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate, UIScrollViewDelegate, UIGestureRecognizerDelegate, WKScriptMessageHandler {
        var onTap: ((CGFloat) -> Void)?
        var onSwipe: ((Int) -> Void)?
        var onProgress: ((Double) -> Void)?
        var onEvent: (([String: Any]) -> Void)?
        var lastHTML = ""
        var lastCommand = ""
        var lastReported: Double = -1
        var paged = false
        weak var swipeLeft: UISwipeGestureRecognizer?
        weak var swipeRight: UISwipeGestureRecognizer?

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let v = g.view, v.bounds.width > 0 else { onTap?(0.5); return }
            let loc = g.location(in: v)
            let fx = max(0, min(1, loc.x / v.bounds.width))
            onTap?(fx)
        }

        @objc func handleSwipe(_ g: UISwipeGestureRecognizer) {
            if g.direction == .left { onSwipe?(1) }
            else if g.direction == .right { onSwipe?(-1) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return true
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "reader", let d = message.body as? [String: Any] {
                onEvent?(d)
            }
        }

        func setPaged(_ on: Bool, in webView: WKWebView) {
            paged = on
            webView.scrollView.isScrollEnabled = !on
            webView.scrollView.bounces = !on
            swipeLeft?.isEnabled = on
            swipeRight?.isEnabled = on
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if !paged { report(scrollView) }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            if !paged { report(scrollView) }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !paged && !decelerate { report(scrollView) }
        }

        func report(_ sv: UIScrollView) {
            let maxY = max(sv.contentSize.height - sv.bounds.height, 1)
            let p = Double(min(max(sv.contentOffset.y / maxY, 0), 1))
            if abs(p - lastReported) > 0.01 {
                lastReported = p
                onProgress?(p)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.userContentController.add(context.coordinator, name: "reader")
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.scrollView.delegate = context.coordinator
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.scrollView.showsVerticalScrollIndicator = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        wv.addGestureRecognizer(tap)
        let sl = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSwipe(_:)))
        sl.direction = .left
        sl.delegate = context.coordinator
        sl.cancelsTouchesInView = false
        sl.isEnabled = false
        wv.addGestureRecognizer(sl)
        let sr = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSwipe(_:)))
        sr.direction = .right
        sr.delegate = context.coordinator
        sr.cancelsTouchesInView = false
        sr.isEnabled = false
        wv.addGestureRecognizer(sr)
        context.coordinator.swipeLeft = sl
        context.coordinator.swipeRight = sr
        context.coordinator.onTap = onTap
        context.coordinator.onSwipe = onSwipe
        context.coordinator.onProgress = onProgress
        context.coordinator.onEvent = onEvent
        context.coordinator.setPaged(paged, in: wv)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onSwipe = onSwipe
        context.coordinator.onProgress = onProgress
        context.coordinator.onEvent = onEvent
        context.coordinator.setPaged(paged, in: uiView)
        if context.coordinator.lastHTML != html {
            context.coordinator.lastHTML = html
            context.coordinator.lastReported = -1
            uiView.loadHTMLString(html, baseURL: nil)
        }
        if context.coordinator.lastCommand != command && !command.isEmpty {
            context.coordinator.lastCommand = command
            uiView.evaluateJavaScript(command, completionHandler: nil)
        }
    }
}

// MARK: - 阅读器

struct BookReaderView: View {
    let bookId: String
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    // 新增阅读偏好（独立于 AppState 持久化，升级不破坏已有数据）
    @AppStorage("readerTurnMode") private var turnMode: String = "scroll"
    @AppStorage("readerFont") private var fontFamily: String = "system"
    @AppStorage("readerParaSpacing") private var paraSpacing: Double = 0.8
    @AppStorage("readerIndent") private var indent: Double = 2.0
    @AppStorage("readerLetterSpacing") private var letterSpacing: Double = 0.0
    @AppStorage("readerBold") private var bold: Bool = false
    @AppStorage("readerBrightness") private var brightness: Double = 1.0
    @AppStorage("readerAnimDuration") private var animDuration: Double = 0.28
    @AppStorage("readerAutoInterval") private var autoInterval: Double = 8.0
    @AppStorage("readerTapLeft") private var tapLeft: String = "prevPage"
    @AppStorage("readerTapCenter") private var tapCenter: String = "menu"
    @AppStorage("readerTapRight") private var tapRight: String = "nextPage"

    @State private var chapters: [BookChapter] = []
    @State private var index: Int = 0
    @State private var loading = false
    @State private var errorText = ""
    @State private var showTOC = false
    @State private var showChrome = false
    @State private var showSettingsPanel = false
    @State private var settingsSection: String = ""
    @State private var showBrightness = false
    @State private var showMoreThemes = false
    @State private var prepared = false
    @State private var savedProgress: Double = 0
    @State private var pageIndex: Int = 0
    @State private var pageCount: Int = 1
    @State private var dragChapter: Double? = nil
    @State private var htmlText: String = ""
    @State private var htmlMode: String = "scroll"
    @State private var jsCommand: String = ""
    @State private var jsSeq: Int = 0
    @State private var autoReading: Bool = false
    @State private var autoCounter: Int = 0
    @State private var settingsGen: Int = 0

    private let autoTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var book: Book? { store.book(by: bookId) }
    private var themeDef: ReaderThemeDef { readerThemeDef(store.state.readerTheme) }
    private var colors: ReaderColors { themeDef.colors }
    private var isDarkTheme: Bool { themeDef.isDark }
    private var fgColor: Color { Color(hex: colors.fg) }
    private var subColor: Color { Color(hex: colors.sub) }
    private var bgColor: Color { Color(hex: colors.bg) }

    private var chapterTitle: String {
        if index >= 0 && index < chapters.count { return chapters[index].title }
        return book?.title ?? ""
    }

    private var chromeVisible: Bool { showChrome || htmlText.isEmpty }

    private var settingsToken: String {
        let a = Int(store.state.fontSize)
        let b = String(format: "%.2f", store.state.lineHeight)
        let c = String(format: "%.2f", paraSpacing)
        let d = String(format: "%.2f", indent)
        let e = String(format: "%.2f", letterSpacing)
        let f = String(format: "%.2f", animDuration)
        return "\(a)|\(b)|\(store.state.readerTheme)|\(turnMode)|\(fontFamily)|\(c)|\(d)|\(e)|\(bold)|\(f)"
    }

    var body: some View {
        ZStack {
            bgColor.ignoresSafeArea()
            contentArea
            if brightness < 0.995 {
                Color.black.opacity((1 - brightness) * 0.7)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            if !chapters.isEmpty && chromeVisible {
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    bottomChrome
                }
                .transition(.opacity)
            }
        }
        .task { await prepare() }
        .onChange(of: settingsToken) { _ in handleSettingsChange() }
        .onReceive(autoTimer) { _ in autoTick() }
        .onDisappear {
            autoReading = false
            store.saveReadingProgress(bookId: bookId, chapterIndex: index, progress: savedProgress)
            store.save()
        }
        .sheet(isPresented: $showTOC) {
            tocSheet
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
    }

    // MARK: 内容区

    @ViewBuilder
    private var contentArea: some View {
        if chapters.isEmpty {
            VStack(spacing: 14) {
                if book == nil {
                    Text("书籍不存在或已移除")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Button("返回") { dismiss() }
                        .buttonStyle(.bordered)
                } else {
                    ProgressView()
                }
            }
        } else if htmlText.isEmpty {
            VStack(spacing: 12) {
                if loading {
                    LoadingRow(text: "正在加载正文…")
                } else {
                    Text(errorText.isEmpty ? "本章暂无内容" : errorText)
                        .font(.footnote)
                        .foregroundColor(subColor)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    if index >= 0 && index < chapters.count && !chapters[index].url.isEmpty {
                        Button("重新加载") {
                            Task { await loadContentIfNeeded() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(pal.accent)
                    }
                }
            }
        } else {
            ReaderWebView(
                html: htmlText,
                paged: htmlMode != "scroll",
                command: jsCommand,
                onTap: { fx in handleContentTap(fx) },
                onSwipe: { dir in turnPage(dir) },
                onProgress: { p in handleScroll(p) },
                onEvent: { e in handleReaderEvent(e) }
            )
            .ignoresSafeArea()

            if loading {
                VStack {
                    HStack(spacing: 6) {
                        ProgressView()
                        Text("加载中…")
                            .font(.caption)
                            .foregroundColor(subColor)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(bgColor.opacity(0.92))
                    .clipShape(Capsule())
                    Spacer()
                }
                .padding(.top, 54)
            }
        }
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: closeReader) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(book?.title ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(chapterTitle)
                    .font(.system(size: 10))
                    .foregroundColor(subColor)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button(action: { showTOC = true }) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: { toggleSettingsPanel() }) {
                Image(systemName: "textformat.size")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundColor(fgColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            bgColor.opacity(0.96)
                .ignoresSafeArea(edges: .top)
        )
    }

    // MARK: 底部菜单

    private var bottomChrome: some View {
        VStack(spacing: 0) {
            if showSettingsPanel {
                settingsPanel
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if showBrightness {
                brightnessRow
            }
            chapterSliderRow
            bottomButtons
        }
        .background(
            bgColor.opacity(0.97)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private var brightnessRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.min")
                .font(.system(size: 13))
                .foregroundColor(subColor)
            Slider(value: $brightness, in: 0.25...1.0, step: 0.05)
                .tint(fgColor.opacity(0.75))
            Image(systemName: "sun.max")
                .font(.system(size: 15))
                .foregroundColor(subColor)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 4)
    }

    private var chapterSliderBinding: Binding<Double> {
        Binding(
            get: { dragChapter ?? Double(index) },
            set: { v in dragChapter = v }
        )
    }

    private var chapterSliderRow: some View {
        VStack(spacing: 2) {
            if let d = dragChapter, !chapters.isEmpty {
                let di = min(max(Int(d.rounded()), 0), chapters.count - 1)
                Text("\(di + 1)/\(chapters.count) · \(chapters[di].title)")
                    .font(.system(size: 10))
                    .foregroundColor(subColor)
                    .lineLimit(1)
                    .padding(.horizontal, 18)
            }
            HStack(spacing: 8) {
                Button(action: { goChapter(index - 1) }) {
                    Text("上一章")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 50, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(index <= 0)
                .opacity(index <= 0 ? 0.35 : 1)

                Slider(
                    value: chapterSliderBinding,
                    in: 0...Double(max(1, chapters.count - 1)),
                    step: 1,
                    onEditingChanged: { editing in
                        if !editing, let d = dragChapter {
                            dragChapter = nil
                            let target = min(max(Int(d.rounded()), 0), max(chapters.count - 1, 0))
                            if target != index { goChapter(target) }
                        }
                    }
                )
                .tint(fgColor.opacity(0.7))
                .disabled(chapters.count <= 1)
                .opacity(chapters.count <= 1 ? 0.4 : 1)

                Button(action: { goChapter(index + 1) }) {
                    Text("下一章")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 50, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(index >= chapters.count - 1)
                .opacity(index >= chapters.count - 1 ? 0.35 : 1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .foregroundColor(fgColor)
        }
    }

    private var bottomButtons: some View {
        HStack(spacing: 0) {
            bottomButton(title: "目录", icon: "list.bullet") {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showSettingsPanel = false
                    settingsSection = ""
                    showBrightness = false
                }
                showTOC = true
            }
            bottomButton(title: "亮度", icon: showBrightness ? "sun.max.fill" : "sun.max") {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showBrightness.toggle()
                    if showBrightness {
                        showSettingsPanel = false
                        settingsSection = ""
                    }
                }
            }
            bottomButton(title: isDarkTheme ? "浅色" : "深色", icon: isDarkTheme ? "sun.max" : "moon") {
                toggleTheme()
            }
            bottomButton(title: "设置", icon: "gearshape") {
                toggleSettingsPanel()
            }
        }
        .padding(.horizontal, 8)
    }

    private func bottomButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .regular))
                Text(title)
                    .font(.system(size: 10))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(fgColor.opacity(0.92))
    }

    private func toggleSettingsPanel() {
        withAnimation(.easeInOut(duration: 0.18)) {
            showSettingsPanel.toggle()
            if showSettingsPanel {
                showBrightness = false
            } else {
                settingsSection = ""
            }
        }
    }

    private func toggleTheme() {
        store.state.readerTheme = isDarkTheme ? "paper" : "night"
    }

    // MARK: 设置面板

    private var settingsPanel: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                fontSizeRow
                themeRow
                turnModeRow
                optionTabsRow
                if settingsSection == "auto" {
                    autoPanel
                } else if settingsSection == "tap" {
                    tapPanel
                } else if settingsSection == "more" {
                    morePanel
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
        }
        .frame(maxHeight: 420)
    }

    private var primaryThemeDefs: [ReaderThemeDef] { Array(readerThemeDefs.prefix(4)) }
    private var extraThemeDefs: [ReaderThemeDef] { Array(readerThemeDefs.dropFirst(4)) }

    private var fontSizeRow: some View {
        HStack(spacing: 10) {
            panelChip("A-") { changeFontSize(-1) }
            Text("\(Int(store.state.fontSize))")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(fgColor)
                .frame(minWidth: 28)
            panelChip("A+") { changeFontSize(1) }
            Spacer()
            panelChip("默认") { resetReaderSettings() }
        }
    }

    private var themeRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(primaryThemeDefs) { t in
                    themeSwatch(t)
                }
                if showMoreThemes {
                    ForEach(extraThemeDefs) { t in
                        themeSwatch(t)
                    }
                }
                Button(action: { withAnimation(.easeInOut(duration: 0.15)) { showMoreThemes.toggle() } }) {
                    Text(showMoreThemes ? "收起主题" : "更多主题")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(fgColor.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(fgColor.opacity(0.08))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 2)
        }
    }

    private func themeSwatch(_ t: ReaderThemeDef) -> some View {
        let selected = store.state.readerTheme == t.id
        return Button(action: { store.state.readerTheme = t.id }) {
            Text("文字")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Color(hex: t.fg))
                .frame(width: 54, height: 38)
                .background(Color(hex: t.bg))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected ? fgColor : fgColor.opacity(0.18), lineWidth: selected ? 2 : 1)
                )
        }
        .buttonStyle(.plain)
    }

    private var turnModeRow: some View {
        HStack(spacing: 6) {
            ForEach(readerTurnModes) { m in
                let selected = turnMode == m.id
                Button(action: { turnMode = m.id }) {
                    VStack(spacing: 4) {
                        Image(systemName: m.icon)
                            .font(.system(size: 16, weight: .regular))
                        Text(m.name)
                            .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundColor(selected ? fgColor : subColor)
                    .background(fgColor.opacity(selected ? 0.14 : 0))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(selected ? fgColor.opacity(0.5) : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var optionTabsRow: some View {
        HStack(spacing: 8) {
            settingsTabButton("自动阅读", "auto")
            settingsTabButton("点击区域", "tap")
            settingsTabButton("更多设置", "more")
            Spacer(minLength: 0)
        }
    }

    private func settingsTabButton(_ title: String, _ key: String) -> some View {
        let active = settingsSection == key
        return Button(action: {
            withAnimation(.easeInOut(duration: 0.15)) {
                settingsSection = active ? "" : key
            }
        }) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: active ? .semibold : .regular))
                Image(systemName: active ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundColor(active ? fgColor : fgColor.opacity(0.8))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(fgColor.opacity(active ? 0.12 : 0.06))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var autoPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { autoReading }, set: { v in
                autoReading = v
                autoCounter = 0
            })) {
                Text("自动翻页")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(fgColor)
            }
            .tint(fgColor.opacity(0.8))
            HStack {
                Text("翻页间隔")
                    .font(.system(size: 12))
                    .foregroundColor(subColor)
                Spacer()
                Text("\(Int(autoInterval)) 秒")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(fgColor)
            }
            Slider(value: $autoInterval, in: 2...30, step: 1)
                .tint(fgColor.opacity(0.75))
                .onChange(of: autoInterval) { _ in autoCounter = 0 }
            Text("开启后每隔设定秒数自动翻到下一页（滚动模式为向下翻一屏），到章末自动进入下一章。")
                .font(.system(size: 10))
                .foregroundColor(subColor)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fgColor.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var tapPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            tapZoneRow("左侧区域", Binding(get: { tapLeft }, set: { tapLeft = $0 }))
            tapZoneRow("中间区域", Binding(get: { tapCenter }, set: { tapCenter = $0 }))
            tapZoneRow("右侧区域", Binding(get: { tapRight }, set: { tapRight = $0 }))
            Text("点击屏幕不同区域执行对应动作；“上一页/下一页”在滚动模式下为向上/向下翻一屏。")
                .font(.system(size: 10))
                .foregroundColor(subColor)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fgColor.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func tapZoneRow(_ title: String, _ value: Binding<String>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(fgColor.opacity(0.9))
            Spacer()
            Menu {
                ForEach(readerTapActions) { a in
                    Button(action: { value.wrappedValue = a.id }) {
                        Text(a.name)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(readerTapActionName(value.wrappedValue))
                        .font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10))
                }
                .foregroundColor(fgColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(fgColor.opacity(0.1))
                .clipShape(Capsule())
            }
        }
    }

    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            sliderRow(
                title: "行距",
                value: Binding(get: { store.state.lineHeight }, set: { store.state.lineHeight = ($0 * 10).rounded() / 10 }),
                range: 1.2...3.0,
                step: 0.1,
                unit: "倍"
            )
            sliderRow(title: "段距", value: $paraSpacing, range: 0...2.0, step: 0.1, unit: "字")
            sliderRow(title: "首行缩进", value: $indent, range: 0...3.0, step: 0.5, unit: "字")
            sliderRow(title: "字间距", value: $letterSpacing, range: 0...3.0, step: 0.5, unit: "px")
            sliderRow(title: "翻页时长", value: $animDuration, range: 0.1...0.6, step: 0.05, unit: "秒")
            Toggle(isOn: $bold) {
                Text("文字加粗")
                    .font(.system(size: 13))
                    .foregroundColor(fgColor.opacity(0.9))
            }
            .tint(fgColor.opacity(0.8))
            HStack {
                Text("字体")
                    .font(.system(size: 13))
                    .foregroundColor(fgColor.opacity(0.9))
                Spacer()
                Menu {
                    ForEach(readerFontDefs) { f in
                        Button(action: { fontFamily = f.id }) {
                            Text(f.name)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(readerFontName(fontFamily))
                            .font(.system(size: 13, weight: .medium))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10))
                    }
                    .foregroundColor(fgColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(fgColor.opacity(0.1))
                    .clipShape(Capsule())
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fgColor.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundColor(subColor)
                Spacer()
                Text(formatValue(value.wrappedValue, step: step) + " " + unit)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(fgColor)
            }
            Slider(value: value, in: range, step: step)
                .tint(fgColor.opacity(0.75))
        }
    }

    private func formatValue(_ v: Double, step: Double) -> String {
        if step < 0.099 { return String(format: "%.2f", v) }
        if step < 0.99 { return String(format: "%.1f", v) }
        return String(format: "%.0f", v)
    }

    private func panelChip(_ title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                .foregroundColor(fgColor.opacity(0.9))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(fgColor.opacity(selected ? 0.16 : 0.08))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func changeFontSize(_ delta: Double) {
        store.state.fontSize = min(30, max(12, store.state.fontSize + delta))
    }

    private func resetReaderSettings() {
        store.state.fontSize = 18
        store.state.lineHeight = 1.8
        store.state.readerTheme = "paper"
        turnMode = "scroll"
        fontFamily = "system"
        paraSpacing = 0.8
        indent = 2.0
        letterSpacing = 0
        bold = false
        animDuration = 0.28
        autoInterval = 8
        brightness = 1.0
        tapLeft = "prevPage"
        tapCenter = "menu"
        tapRight = "nextPage"
        autoReading = false
    }

    // MARK: 目录

    private var tocSheet: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(chapters.indices, id: \.self) { i in
                        let c = chapters[i]
                        Button(action: {
                            showTOC = false
                            goChapter(i)
                        }) {
                            HStack(spacing: 8) {
                                if i == index {
                                    Image(systemName: "bookmark.fill")
                                        .font(.system(size: 11))
                                        .foregroundColor(pal.accent)
                                }
                                Text(c.title)
                                    .font(.system(size: 14, weight: i == index ? .semibold : .regular))
                                    .foregroundColor(i == index ? pal.accent : fgColor)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(pal.card)
                        .id(i)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(bgColor.ignoresSafeArea())
                .onAppear {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
            .navigationTitle("目录 · \(chapters.count) 章")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { showTOC = false }
                        .foregroundColor(pal.accent)
                }
            }
        }
        .preferredColorScheme(isDarkTheme ? .dark : .light)
    }

    // MARK: HTML 重建

    private func currentStyle() -> ReaderStyle {
        let font = readerFontDefs.first(where: { $0.id == fontFamily }) ?? readerFontDefs[0]
        return ReaderStyle(
            fontSize: Int(store.state.fontSize),
            lineHeight: store.state.lineHeight,
            paraSpacing: paraSpacing,
            indent: indent,
            letterSpacing: letterSpacing,
            bold: bold,
            fontCSS: font.css,
            colors: colors
        )
    }

    private func rebuildHTML(keepPage: Bool, fraction: Double) {
        guard index >= 0 && index < chapters.count else { htmlText = ""; return }
        let content = chapters[index].content
        if content.isEmpty { htmlText = ""; return }
        let style = currentStyle()
        let restore = (keepPage && htmlMode == turnMode) ? pageIndex : -1
        htmlText = buildReaderHTML(
            title: chapters[index].title,
            content: content,
            style: style,
            mode: turnMode,
            restorePage: restore,
            progress: fraction,
            anim: animDuration
        )
        htmlMode = turnMode
    }

    private func handleSettingsChange() {
        guard prepared, !chapters.isEmpty, index >= 0, index < chapters.count else { return }
        if chapters[index].content.isEmpty { return }
        settingsGen += 1
        let gen = settingsGen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            if self.settingsGen == gen {
                self.performSettingsRebuild()
            }
        }
    }

    private func performSettingsRebuild() {
        guard prepared, !chapters.isEmpty, index >= 0, index < chapters.count else { return }
        if chapters[index].content.isEmpty { return }
        rebuildHTML(keepPage: htmlMode == turnMode, fraction: savedProgress)
    }

    // MARK: 交互

    private func runJS(_ body: String) {
        jsSeq += 1
        jsCommand = body + "/*\(jsSeq)*/"
    }

    private func turnPage(_ dir: Int) {
        guard !htmlText.isEmpty else { return }
        runJS("window.readerTurn&&window.readerTurn(\(dir >= 0 ? 1 : -1))")
    }

    private func handleContentTap(_ fx: CGFloat) {
        if showChrome {
            closeMenu()
            return
        }
        let action: String
        if fx < 0.33 {
            action = tapLeft
        } else if fx > 0.67 {
            action = tapRight
        } else {
            action = tapCenter
        }
        performTapAction(action)
    }

    private func performTapAction(_ action: String) {
        switch action {
        case "menu":
            openMenu()
        case "prevPage":
            turnPage(-1)
        case "nextPage":
            turnPage(1)
        case "prevChapter":
            goChapter(index - 1, toEnd: true)
        case "nextChapter":
            goChapter(index + 1)
        default:
            break
        }
    }

    private func openMenu() {
        withAnimation(.easeInOut(duration: 0.18)) {
            showChrome = true
        }
    }

    private func closeMenu() {
        withAnimation(.easeInOut(duration: 0.18)) {
            showChrome = false
            showSettingsPanel = false
            settingsSection = ""
            showBrightness = false
        }
    }

    private func handleReaderEvent(_ e: [String: Any]) {
        let type = e["type"] as? String ?? ""
        switch type {
        case "ready", "page":
            guard let n = (e["pages"] as? NSNumber)?.intValue ?? (e["pages"] as? Int) else { return }
            let p = (e["page"] as? NSNumber)?.intValue ?? (e["page"] as? Int) ?? 0
            pageCount = max(1, n)
            pageIndex = p
            if htmlMode != "scroll" && turnMode != "scroll" {
                let prog = pageCount > 1 ? Double(pageIndex) / Double(pageCount - 1) : 1.0
                savedProgress = min(1, max(0, prog))
                store.saveReadingProgress(bookId: bookId, chapterIndex: index, progress: savedProgress)
            }
        case "atEnd":
            if index < chapters.count - 1 {
                goChapter(index + 1)
            } else {
                store.showToast("已经是最后一章了")
            }
        case "atStart":
            if index > 0 {
                goChapter(index - 1, toEnd: true)
            } else {
                store.showToast("已经是第一章了")
            }
        default:
            break
        }
    }

    private func handleScroll(_ p: Double) {
        guard turnMode == "scroll" && htmlMode == "scroll" else { return }
        if abs(p - savedProgress) > 0.01 {
            savedProgress = p
            store.saveReadingProgress(bookId: bookId, chapterIndex: index, progress: p)
        }
    }

    private func autoTick() {
        guard autoReading, !htmlText.isEmpty else { return }
        if showChrome { return }
        autoCounter += 1
        if Double(autoCounter) >= max(2, autoInterval) {
            autoCounter = 0
            turnPage(1)
        }
    }

    // MARK: 逻辑

    private func prepare() async {
        if prepared { return }
        prepared = true
        guard let b = store.book(by: bookId) else { return }
        if b.isLocal && !b.contentFile.isEmpty {
            chapters = store.loadBookChapters(b)
        } else {
            chapters = b.chapters
        }
        if chapters.isEmpty {
            errorText = "本书没有可读章节"
            return
        }
        index = min(max(0, b.chapterIndex), chapters.count - 1)
        savedProgress = b.progress
        await loadContentIfNeeded()
    }

    private func loadContentIfNeeded() async {
        guard index >= 0 && index < chapters.count else { return }
        if !chapters[index].content.isEmpty {
            rebuildHTML(keepPage: false, fraction: savedProgress)
            return
        }
        let target = index
        let url = chapters[target].url
        if url.isEmpty {
            errorText = "本章暂无内容"
            htmlText = ""
            loading = false
            return
        }
        loading = true
        errorText = ""
        do {
            let text: String
            if let b = store.book(by: bookId), b.format == "kuwo" {
                text = try await KuwoService.fetchContent(chapterUrl: url)
            } else if let b = store.book(by: bookId), let src = store.state.bookSources.first(where: { $0.id == b.sourceId }) {
                text = try await BookService.fetchContent(source: src, chapterUrl: url)
            } else {
                throw NetError.message("找不到该书对应的书源")
            }
            if target < chapters.count {
                chapters[target].content = text
            }
            loading = false
            if index == target {
                errorText = ""
                rebuildHTML(keepPage: false, fraction: savedProgress)
            }
        } catch {
            loading = false
            if index == target {
                errorText = error.localizedDescription
            }
        }
    }

    private func goChapter(_ newIndex: Int, toEnd: Bool = false) {
        guard newIndex >= 0 && newIndex < chapters.count else { return }
        index = newIndex
        pageIndex = 0
        pageCount = 1
        savedProgress = toEnd ? 0.999 : 0
        errorText = ""
        dragChapter = nil
        showSettingsPanel = false
        settingsSection = ""
        showBrightness = false
        showChrome = false
        store.saveReadingProgress(bookId: bookId, chapterIndex: newIndex, progress: savedProgress)
        if chapters[newIndex].content.isEmpty {
            htmlText = ""
            loading = true
            Task { await loadContentIfNeeded() }
        } else {
            rebuildHTML(keepPage: false, fraction: savedProgress)
        }
    }

    private func closeReader() {
        store.saveReadingProgress(bookId: bookId, chapterIndex: index, progress: savedProgress)
        store.save()
        dismiss()
    }
}