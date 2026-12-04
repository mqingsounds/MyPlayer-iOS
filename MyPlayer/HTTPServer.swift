import Foundation
import Network

// MARK: - 极简 HTTP 服务器（NWListener，专为局域网控制后台）
final class HTTPServer {
    static let shared = HTTPServer()
    static let port: UInt16 = 8081

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "myplayer.http")

    func start() {
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            // 触发 iOS 本地网络授权弹窗的关键：启用点对点 + 注册 Bonjour 服务
            params.includePeerToPeer = true
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            l.service = NWListener.Service(name: "MyPlayer", type: "_http._tcp")
            l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
            l.start(queue: queue)
            listener = l
            print("HTTP 控制后台已启动 :\(Self.port)")
        } catch {
            print("HTTP 服务器启动失败: \(error)")
        }
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        read(conn, buf: Data(), headerRange: nil)
    }

    private func read(_ conn: NWConnection, buf: Data, headerRange: Range<Data.Index>?) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, _, error in
            guard let self = self else { conn.cancel(); return }
            if error != nil { conn.cancel(); return }
            var b = buf
            if let d = data, !d.isEmpty { b.append(d) }

            if let he = headerRange {
                let need = Self.contentLength(of: b, headerEnd: he) ?? 0
                if b.count - he.upperBound >= need {
                    self.respond(conn, raw: b, headerEnd: he)
                } else {
                    self.read(conn, buf: b, headerRange: he)
                }
                return
            }
            if let r = b.range(of: Data("\r\n\r\n".utf8)) {
                let need = Self.contentLength(of: b, headerEnd: r) ?? 0
                if b.count - r.upperBound >= need {
                    self.respond(conn, raw: b, headerEnd: r)
                } else {
                    self.read(conn, buf: b, headerRange: r)
                }
                return
            }
            if b.count > (1 << 20) { conn.cancel() } else { self.read(conn, buf: b, headerRange: nil) }
        }
    }

    private static func contentLength(of data: Data, headerEnd: Range<Data.Index>) -> Int? {
        // 请求头 = 分隔符之前的部分（此前误取分隔符本身，导致 Content-Length 永远解析不到）
        let head = String(data: data.subdata(in: data.startIndex..<headerEnd.lowerBound), encoding: .utf8) ?? ""
        for line in head.components(separatedBy: "\r\n") {
            let lr = line.lowercased()
            if lr.hasPrefix("content-length:") {
                return Int(lr.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return 0
    }

    private func respond(_ conn: NWConnection, raw: Data, headerEnd: Range<Data.Index>) {
        let head = String(data: raw.subdata(in: raw.startIndex..<headerEnd.lowerBound), encoding: .utf8) ?? ""
        let lines = head.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "GET / HTTP/1.1").components(separatedBy: " ")
        let method = parts.count > 0 ? parts[0] : "GET"
        let full = parts.count > 1 ? parts[1] : "/"
        var path = full
        var query: [String: String] = [:]
        if let qm = full.firstIndex(of: "?") {
            path = String(full[full.startIndex..<qm])
            for kv in full[full.index(after: qm)...].components(separatedBy: "&") {
                let p = kv.components(separatedBy: "=")
                if p.count == 2,
                   let k = p[0].removingPercentEncoding,
                   let v = p[1].removingPercentEncoding {
                    query[k] = v
                }
            }
        }
        let body = raw.subdata(in: headerEnd.upperBound..<raw.count)
        let req = Req(method: method, path: path, query: query, body: body)

        let resp = ServerRoutes.route(req)   // 路由在主线程同步执行，状态一致
        var out = Data("HTTP/1.1 \(resp.status)\r\nContent-Type: \(resp.mime)\r\nContent-Length: \(resp.body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n".utf8)
        out.append(resp.body)
        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }
}

// MARK: - 路由
struct Req {
    let method: String
    let path: String
    let query: [String: String]
    let body: Data
    func json() -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    }
}
struct Resp {
    var status = "200 OK"
    var mime = "application/json; charset=utf-8"
    var body: Data = Data("{}".utf8)
    static func json(_ obj: Any) -> Resp {
        Resp(body: (try? JSONSerialization.data(withJSONObject: obj)) ?? Data())
    }
    static func text(_ s: String) -> Resp {
        Resp(mime: "text/plain; charset=utf-8", body: Data(s.utf8))
    }
}

enum ServerRoutes {
    static func route(_ req: Req) -> Resp {
        var result: Resp = Resp.json(["error": "not found"])
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.main.async {
            result = handle(req)
            group.leave()
        }
        group.wait()
        return result
    }

    static func handle(_ req: Req) -> Resp {
        let c = PlayerController.shared
        switch req.path {

        case "/", "/index.html":
            return Resp(mime: "text/html; charset=utf-8", body: Data(WebUI.html.utf8))

        case "/api/status":
            var mainObj: [String: Any] = [
                "playing": c.main.isPlaying, "path": c.main.currentPath,
                "position": c.main.position, "duration": c.main.durationSec,
                "volume": c.main.volume,
                "rect": ["x": c.main.rect.origin.x, "y": c.main.rect.origin.y,
                         "w": c.main.rect.width, "h": c.main.rect.height]]
            var secObj: [String: Any] = [
                "playing": c.second.isPlaying, "path": c.second.currentPath,
                "position": c.second.position, "duration": c.second.durationSec,
                "volume": c.second.volume,
                "rect": ["x": c.second.rect.origin.x, "y": c.second.rect.origin.y,
                         "w": c.second.rect.width, "h": c.second.rect.height]]
            _ = (mainObj, secObj)
            return Resp.json([
                "ip": PlayerController.wifiIP() ?? "",
                "port": Int(HTTPServer.port),
                "main": mainObj, "second": secObj,
                "image": ["visible": c.image.visible, "path": c.image.path,
                          "rect": ["x": c.image.rect.origin.x, "y": c.image.rect.origin.y,
                                   "w": c.image.rect.width, "h": c.image.rect.height]],
                "files": PlayerController.listVideos(),
                "images": PlayerController.listImages()])

        case "/api/play":
            guard let j = req.json(), let src = j["source"] as? String else { return Resp.json(["ok": false])
            }
            let target = j["target"] as? String ?? "main"
            c.window(target)?.play(src)
            return Resp.json(["ok": true])

        case "/api/pause":
            let target = req.json()? ["target"] as? String ?? "main"
            c.window(target)?.togglePause()
            return Resp.json(["ok": true])

        case "/api/stop":
            let target = req.json()? ["target"] as? String ?? "main"
            c.window(target)?.stop()
            return Resp.json(["ok": true])

        case "/api/volume":
            guard let j = req.json(), let v = j["volume"] as? Int else { return Resp.json(["ok": false]) }
            let target = j["target"] as? String ?? "main"
            c.window(target)?.volume = max(0, min(100, v))
            return Resp.json(["ok": true])

        case "/api/rect":
            guard let j = req.json() else { return Resp.json(["ok": false]) }
            let target = j["target"] as? String ?? "main"
            let rect = readRect(j)
            if let w = c.window(target), let r = rect {
                w.rect = r
                return Resp.json(["ok": true])
            }
            return Resp.json(["ok": false])

        case "/api/image":
            guard let j = req.json() else { return Resp.json(["ok": false]) }
            let action = j["action"] as? String ?? ""
            switch action {
            case "show":
                if let p = j["path"] as? String { c.image.path = p }
                c.image.visible = true
            case "hide":
                c.image.visible = false
            case "rect":
                if let r = readRect(j) { c.image.rect = r }
            default: break
            }
            return Resp.json(["ok": true])

        // —— 分片上传（视频 / 图片通用）——
        case "/api/upload/start":
            guard let name = req.query["name"]?.replacingOccurrences(of: "/", with: "_"),
                  let dir = req.query["dir"], dir == "images" || dir == "videos" else {
                return Resp.json(["ok": false])
            }
            let base = dir == "images" ? PlayerController.imagesDir : PlayerController.videosDir
            let url = base.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            return Resp.json(["ok": true, "size": 0])

        case "/api/upload/chunk":
            guard let name = req.query["name"]?.replacingOccurrences(of: "/", with: "_"),
                  let dir = req.query["dir"], dir == "images" || dir == "videos" else {
                return Resp.json(["ok": false])
            }
            let base = dir == "images" ? PlayerController.imagesDir : PlayerController.videosDir
            let url = base.appendingPathComponent(name)
            guard let fh = try? FileHandle(forWritingTo: url) else { return Resp.json(["ok": false]) }
            defer { try? fh.close() }
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: req.body)
            return Resp.json(["ok": true, "received": req.body.count])

        case "/api/upload/done":
            guard let name = req.query["name"]?.replacingOccurrences(of: "/", with: "_"),
                  let dir = req.query["dir"], dir == "images" || dir == "videos" else {
                return Resp.json(["ok": false])
            }
            let base = dir == "images" ? PlayerController.imagesDir : PlayerController.videosDir
            let size = (try? FileManager.default.attributesOfItem(atPath: base.appendingPathComponent(name).path)[.size] as? Int) ?? 0
            return Resp.json(["ok": true, "size": size ?? 0])

        default:
            return Resp.json(["error": "not found"])
        }
    }

    static func readRect(_ j: [String: Any]) -> CGRect? {
        guard let x = j["x"] as? Double, let y = j["y"] as? Double,
              let w = j["w"] as? Double, let h = j["h"] as? Double else { return nil }
        return CGRect(x: max(0, min(1, x)), y: max(0, min(1, y)),
                      width: max(0.05, min(1, w)), height: max(0.05, min(1, h)))
    }
}

// MARK: - 控制后台网页（单文件内嵌）
enum WebUI {
    static let html = """
<!DOCTYPE html>
<html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>MyPlayer 控制后台</title>
<style>
body{font-family:system-ui,-apple-system,sans-serif;background:#111;color:#eee;margin:0;padding:14px}
h1{font-size:18px;margin:0 0 10px}
h2{font-size:14px;color:#8fd;margin:14px 0 6px;border-bottom:1px solid #333;padding-bottom:4px}
.box{background:#1b1b1b;border:1px solid #333;border-radius:8px;padding:10px;margin-bottom:10px}
.btn{background:#2d6cdf;color:#fff;border:0;border-radius:6px;padding:6px 12px;margin:2px;cursor:pointer;font-size:13px}
.btn.warn{background:#c0392b}.btn.ok{background:#1e8e4e}
input[type=text]{width:calc(100% - 80px);background:#0d0d0d;color:#eee;border:1px solid #444;border-radius:6px;padding:6px}
input[type=range]{width:150px;vertical-align:middle}
input[type=file]{color:#ccc;font-size:12px}
.file{display:inline-block;background:#26303a;border-radius:6px;padding:5px 10px;margin:2px;cursor:pointer;font-size:12px}
.file:hover{background:#33424f}
table{width:100%;font-size:12px;border-collapse:collapse}
td{padding:3px 6px;border-bottom:1px solid #222}
.st{color:#7f8c8d;font-size:12px}
#bar{height:6px;background:#333;border-radius:3px;overflow:hidden;margin-top:6px;display:none}
#barin{height:100%;width:0;background:#2d6cdf}
.row{display:flex;flex-wrap:wrap;align-items:center;gap:6px}
label{font-size:12px;color:#aaa;width:64px;display:inline-block}
</style></head><body>
<h1>🎬 MyPlayer 控制后台 <span class="st" id="host"></span></h1>

<div class="box"><h2>视频文件</h2><div id="files" class="st">加载中…</div>
<div class="row" style="margin-top:8px">
<input type="text" id="url" placeholder="或输入网络流地址 rtsp:// http:// …">
<button class="btn" onclick="playUrl()">▶ 主窗口</button>
<button class="btn" onclick="playUrl('second')">▶ 第二路</button>
</div></div>

<div class="box"><h2>主窗口</h2>
<button class="btn ok" onclick="api('/api/play',{source:st.main.path})">▶ 播放</button>
<button class="btn" onclick="api('/api/pause',{target:'main'})">⏯ 暂停/继续</button>
<button class="btn warn" onclick="api('/api/stop',{target:'main'})">⏹ 停止</button>
<div class="row"><label>音量</label><input type="range" min="0" max="100" id="volMain"
 oninput="api('/api/volume',{target:'main',volume:+this.value})"><span id="volMainV"></span></div>
<table><tr><td>位置X</td><td><input type="range" min="0" max="100" id="mx"
 oninput="setRect('main','x',this.value/100)"></td>
 <td>Y</td><td><input type="range" min="0" max="100" id="my"
 oninput="setRect('main','y',this.value/100)"></td></tr>
<tr><td>宽</td><td><input type="range" min="5" max="100" id="mw"
 oninput="setRect('main','w',this.value/100)"></td>
 <td>高</td><td><input type="range" min="5" max="100" id="mh"
 oninput="setRect('main','h',this.value/100)"></td></tr></table>
<div class="st" id="mainInfo"></div></div>

<div class="box"><h2>第二路窗口（默认静音）</h2>
<button class="btn ok" onclick="api('/api/play',{source:st.second.path})">▶ 播放</button>
<button class="btn" onclick="api('/api/pause',{target:'second'})">⏯ 暂停/继续</button>
<button class="btn warn" onclick="api('/api/stop',{target:'second'})">⏹ 停止</button>
<div class="row"><label>音量</label><input type="range" min="0" max="100" id="volSec"
 oninput="api('/api/volume',{target:'second',volume:+this.value})"></div>
<div class="row"><label>位置X</label><input type="range" min="0" max="100" id="sx"
 oninput="setRect('second','x',this.value/100)">
<label>Y</label><input type="range" min="0" max="100" id="sy"
 oninput="setRect('second','y',this.value/100)"></div>
<div class="row"><label>宽</label><input type="range" min="5" max="100" id="sw"
 oninput="setRect('second','w',this.value/100)">
<label>高</label><input type="range" min="5" max="100" id="sh"
 oninput="setRect('second','h',this.value/100)"></div>
<div class="st" id="secInfo"></div></div>

<div class="box"><h2>图片叠加</h2>
<input type="file" id="imgFile" accept="image/*">
<button class="btn" onclick="upload('images')">上传图片</button>
<div id="imgs" style="margin-top:6px"></div>
<button class="btn ok" onclick="api('/api/image',{action:'show'})">👁 显示</button>
<button class="btn warn" onclick="api('/api/image',{action:'hide'})">隐藏</button>
<div class="row"><label>位置X</label><input type="range" min="0" max="100" id="ix"
 oninput="setImgRect('x',this.value/100)">
<label>Y</label><input type="range" min="0" max="100" id="iy"
 oninput="setImgRect('y',this.value/100)"></div>
<div class="row"><label>宽</label><input type="range" min="5" max="100" id="iw"
 oninput="setImgRect('w',this.value/100)">
<label>高</label><input type="range" min="5" max="100" id="ih"
 oninput="setImgRect('h',this.value/100)"></div>
</div>

<div class="box"><h2>上传视频</h2>
<input type="file" id="vidFile" accept="video/*,.mkv,.rmvb,.ts">
<button class="btn" onclick="upload('videos')">⬆ 上传</button>
<div id="bar"><div id="barin"></div></div>
<div class="st" id="upstat"></div></div>

<script>
let st={main:{path:''},second:{path:''},image:{rect:{}}};
async function api(p,body){await fetch(p,{method:'POST',
 body:JSON.stringify(body||{})});refresh()}
function playUrl(t){const u=document.getElementById('url').value.trim();
 if(u)api('/api/play',{source:u,target:t||'main'})}
function setRect(t,k,v){let r=st[t].rect;r[k]=v;api('/api/rect',{target:t,x:r.x,y:r.y,w:r.w,h:r.h})}
function setImgRect(k,v){let r=st.image.rect;r[k]=v;
 api('/api/image',{action:'rect',x:r.x,y:r.y,w:r.w,h:r.h})}
async function upload(dir){
 const f=document.getElementById(dir==='videos'?'vidFile':'imgFile').files[0];
 if(!f){alert('先选文件');return}
 const bar=document.getElementById('bar'),bin=document.getElementById('barin'),
 stat=document.getElementById('upstat');
 bar.style.display='block';stat.textContent='上传中…';
 await fetch(`/api/upload/start?name=${encodeURIComponent(f.name)}&dir=${dir}`,{method:'POST'});
 const CH=4*1024*1024;
 for(let off=0;off<f.size;off+=CH){
  const chunk=f.slice(off,Math.min(off+CH,f.size));
  await fetch(`/api/upload/chunk?name=${encodeURIComponent(f.name)}&dir=${dir}`,
   {method:'POST',body:chunk});
  bin.style.width=(100*(off+CH)/f.size)+'%';
 }
 await fetch(`/api/upload/done?name=${encodeURIComponent(f.name)}&dir=${dir}`,{method:'POST'});
 stat.textContent='✅ '+f.name+' 上传完成';refresh();
}
async function refresh(){
 try{
  st=await (await fetch('/api/status')).json();
 }catch(e){return}
 document.getElementById('host').textContent=st.ip?('http://'+st.ip+':'+st.port):'';
 document.getElementById('volMainV').textContent=st.main.volume;
 const fl=document.getElementById('files');
 fl.innerHTML=(st.files||[]).map(f=>
  `<span class="file" onclick="api('/api/play',{source:${JSON.stringify(f)}})" title="点击播放">${f}</span>`).join(' ')||'（空：请上传视频）';
 document.getElementById('imgs').innerHTML=(st.images||[]).map(f=>
  `<span class="file" onclick="api('/api/image',{action:'show',path:${JSON.stringify(f)}})" title="点击显示">${f}</span>`).join(' ')||'';
 const mi=document.getElementById('mainInfo');
 mi.textContent=st.main.playing?('▶ '+st.main.path+' '+fmt(st.main.position*st.main.duration)+'/'+fmt(st.main.duration)):
  ('停止'+(st.main.path?(' · '+st.main.path):''));
 document.getElementById('secInfo').textContent=st.second.playing?('▶ '+st.second.path):'停止';
 const set=(id,v)=>{const e=document.getElementById(id);if(e)e.value=Math.round(v*100)};
 set('mx',st.main.rect.x);set('my',st.main.rect.y);set('mw',st.main.rect.w);set('mh',st.main.rect.h);
 set('sx',st.second.rect.x);set('sy',st.second.rect.y);set('sw',st.second.rect.w);set('sh',st.second.rect.h);
 set('ix',st.image.rect.x);set('iy',st.image.rect.y);set('iw',st.image.rect.w);set('ih',st.image.rect.h);
 const vm=document.getElementById('volMain'),vs=document.getElementById('volSec');
 vm.value=st.main.volume;vs.value=st.second.volume;
}
function fmt(s){s=Math.max(0,Math.round(s||0));const m=Math.floor(s/60);
 return m+':'+String(s%60).padStart(2,'0')}
refresh();setInterval(refresh,1500);
</script></body></html>
"""
}
