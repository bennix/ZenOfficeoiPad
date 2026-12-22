import UIKit
import WebKit
import XCTest
@testable import ZenOfficeiPad

final class SlideRoundtripTests: XCTestCase {
    @MainActor func testLocalTemplatePreviewAppendAndReopen() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let folder = host.store.root.appendingPathComponent("GordenPPT")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: folder.path), "Optional local template library")
        host.newSession("slides")
        let session = try XCTUnwrap(host.active)
        let web = session.webView
        for _ in 0..<150 {
            if (try? await web.evaluateJavaScript("!!document.querySelector('.gorden-options img')")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let output = try await web.callAsyncJavaScript("""
          const api = window.slidesApi, g = api.gorden;
          const templates = await g.list();
          const images = [...document.querySelectorAll('.gorden-options img')].filter(img => img.naturalWidth > 0).length;
          const item = templates.find(t => t.slug === 'minimal-business-summary') || templates[0];
          if (!item) throw Error('Template list empty');
          const pages = await g.layouts(item.slug);
          const fill = (p, word) => ({slide:p.slide_number, texts:p.text_slots.map(()=>word)});
          const first = await g.create(item.slug, 960, 'ZenOffice test', [fill(pages[0],'首页')]);
          const second = await g.append(first.path, 1, fill(pages[1],'次页'));
          const now = await api.getRenderSlides();
          await g.finish(first.path);
          const saved = await api.openPptxPath(first.path,960);
          const content = slide => {
            const text = [];
            JSON.stringify(slide.nodes, (key, value) => {
              if (key === 'text' && typeof value === 'string') text.push(value);
              return value;
            });
            return text.join('');
          };
          const found = (slide, word) => content(slide).includes(word);
          return {path:first.path, templates:templates.length, images,
              immediate:first.slides.length===1 && found(first.slides[0],'首页') && found(second,'次页') && now.length===2,
              restored:saved.slides.length===2 && found(saved.slides[0],'首页') && found(saved.slides[1],'次页')};
          """, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        if let path = output?["path"] as? String { try? FileManager.default.removeItem(atPath: path) }
        XCTAssertGreaterThan(output?["templates"] as? Int ?? 0, 0)
        XCTAssertGreaterThan(output?["images"] as? Int ?? 0, 0)
        XCTAssertEqual(output?["immediate"] as? Bool, true)
        XCTAssertEqual(output?["restored"] as? Bool, true)
    }

    func testBlankPresentationsHaveSeparateChats() throws {
        let first = "unsaved-" + UUID().uuidString
        let second = "unsaved-" + UUID().uuidString
        let file = "/Documents/" + UUID().uuidString + ".pptx"
        let saved = LocalMemory.chatID(path: file, temporary: first)
        defer {
            for id in [first, second, saved] { UserDefaults.standard.removeObject(forKey: "chat." + id) }
        }
        XCTAssertEqual(LocalMemory.chatID(path: nil, temporary: first), first)
        XCTAssertEqual(LocalMemory.chatID(path: "", temporary: first), first)
        try LocalMemory.storeJSON([["role": "user", "text": "first deck"]], key: "chat." + first)
        let fresh = LocalMemory.chatID(path: "", temporary: second)
        XCTAssertEqual(fresh, second)
        XCTAssertTrue(LocalMemory.messages(fresh).isEmpty)
        try LocalMemory.storeJSON(LocalMemory.messages(first), key: "chat." + saved)
        let reopened = LocalMemory.chatID(path: file, temporary: second)
        XCTAssertEqual(LocalMemory.messages(reopened).first?["text"] as? String, "first deck")
    }

    @MainActor func testNotesAndCommentsSurviveSaveAndReopen() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let root = try XCTUnwrap(Bundle.main.url(forResource: "dist", withExtension: nil))
        let session = EditorSession(module: "slides", path: nil, root: root)
        session.bridge = NativeBridge(host: host, session: session)
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        session.webView.load(URLRequest(url: URL(string: "zenoffice://app/acceptance.html")!))
        for _ in 0..<100 {
            if (try? await session.webView.evaluateJavaScript("typeof window.slidesApi?.newBlank === 'function'")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let firstID = "unsaved-" + UUID().uuidString
        let secondID = "unsaved-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: "chat." + firstID) }
        let result = try await session.webView.callAsyncJavaScript("""
            const api = window.slidesApi, chat = window.projectApi;
            const first = await api.newBlank(900);
            const ids = await chat.resolveChat({filePath:first.path, tempChatId:firstID});
            await chat.appendChat({...ids, role:'user', text:'first deck'});
            await api.setNotes({slideIndex:0, text:'备注正文'});
            await api.addComment({slideIndex:0, text:'批注正文'});
            const saved = await api.save();
            await chat.rebindChat({tempChatId:ids.chatId, newFilePath:saved.path});
            const second = await api.newBlank(900);
            const fresh = await chat.resolveChat({filePath:second.path, tempChatId:secondID});
            const blankHistory = await chat.loadChat(fresh);
            const reopened = await api.openPptxPath(saved.path, 900);
            const previous = await chat.resolveChat({filePath:reopened.path, tempChatId:secondID});
            const history = await chat.loadChat(previous);
            return {path:saved.path, notes:await api.getNotes(0), comments:await api.getComments(0),
                    newChat:fresh.chatId, blankCount:blankHistory.length, savedText:history[0]?.text};
            """, arguments: ["firstID": firstID, "secondID": secondID], in: nil, contentWorld: .page) as? [String: Any]
        let path = try XCTUnwrap(result?["path"] as? String)
        defer {
            try? FileManager.default.removeItem(atPath: path)
            UserDefaults.standard.removeObject(forKey: "chat." + LocalMemory.chatID(path: path, temporary: firstID))
        }
        XCTAssertEqual(result?["newChat"] as? String, secondID)
        XCTAssertEqual(result?["blankCount"] as? Int, 0)
        XCTAssertEqual(result?["savedText"] as? String, "first deck")
        XCTAssertEqual(result?["notes"] as? String, "备注正文")
        XCTAssertEqual((result?["comments"] as? [[String: Any]])?.first?["text"] as? String, "批注正文")
    }
    @MainActor func testProgressiveEditablePages() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let root = try XCTUnwrap(Bundle.main.url(forResource: "dist", withExtension: nil))
        let session = EditorSession(module: "slides", path: nil, root: root)
        session.bridge = NativeBridge(host: host, session: session)
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        session.webView.load(URLRequest(url: URL(string: "zenoffice://app/acceptance.html")!))
        for _ in 0..<100 {
            if (try? await session.webView.evaluateJavaScript("typeof window.slidesApi?.newBlank === 'function'")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let outcome = try await session.webView.callAsyncJavaScript("""
          const api = window.slidesApi;
          const page = title => '<html><body style="margin:0"><h1 data-pptx-kind="text" style="position:absolute;left:60px;top:40px;font-size:48px">'+title+'</h1></body></html>';
          const illustration = '<img data-pptx-kind="image" style="position:absolute;left:420px;top:200px;width:320px;height:220px" src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC">';
          const first = await api.htmlToPptx([page('第一张测试页').replace('</body>', illustration+'</body>')],900,'replace',0,'逐页验收');
          if(first.error) return first;
          const one = await api.openPptxPath(first.path,900);
          const initial=one.slides[0].nodes.find(n=>n.type==='picture');
          const resize={slideIndex:0,sourceId:initial.sourceId,xPx:initial.box.x,yPx:initial.box.y,wPx:160,hPx:104,rotationDeg:0,fitWidthPx:900};
          const changed=await api.editTransform(resize);
          const sized=s=>s?.nodes.some(n=>n.type==='picture' && Math.abs(n.box.w-160)<0.1 && Math.abs(n.box.h-104)<0.1);
          if(!sized(changed)) return {error:'resize was not committed'};
          await api.save();
          const restored=await api.openPptxPath(first.path,900);
          if(!sized(restored.slides[0])) return {error:'resize lost on reopen'};
          const titleNode=restored.slides[0].nodes.find(n=>n.text?.lines.some(l=>l.runs.some(r=>r.text)));
          const fitBox={...resize,sourceId:titleNode.sourceId,wPx:84,hPx:28};
          const fits=s=>{
            const node=s.nodes.find(n=>n.text?.lines.some(l=>l.runs.some(r=>r.text)));
            return node?.text.wrap && node.text.fontScale<1 &&
              node.text.contentHeight+node.text.insets.t+node.text.insets.b <= node.box.h+0.5;
          };
          if(!fits(await api.editTransform(fitBox))) return {error:'resized title does not fit'};
          await api.save();
          if(!fits((await api.openPptxPath(first.path,900)).slides[0])) return {error:'title fit lost on reopen'};
          const picture=(await api.getRenderSlides())[0].nodes.find(n=>n.type==='picture').sourceId;
          const objects=s=>s.nodes.filter(n=>!n.decoration);
          for (const [dir,end] of [['back',0],['forward',1],['backward',0],['front',-1]]) {
            const ordered=await api.reorderElement({slideIndex:0,sourceId:picture,dir});
            const current=ordered ?? (await api.getRenderSlides())[0];
            if(objects(current).at(end)?.sourceId!==picture) return {error:'incorrect layer '+dir};
          }
          await api.save();
          const layerDeck=await api.openPptxPath(first.path,900);
          if(objects(layerDeck.slides[0]).at(-1)?.type!=='picture') return {error:'layer lost on reopen'};
          const next = await api.htmlToPptx([page('第二张测试页')],900,'append');
          if(next.error) return next;
          const both = await api.openPptxPath(first.path,900);
          const bg = await api.editBackground({slideIndex:1,color:'#142D2B',fitWidthPx:900});
          const all = await api.editBackground({slideIndex:-1,color:'#FFFFFF',fitWidthPx:900});
          const start = performance.now();
          const styled = await api.quickDesign({slideIndex:1,background:'#142D2B',color:'#F4F8F3',accent:'#ACE5C4',font:'Aptos',large:true});
          const quickMs = performance.now()-start;
          if(!Array.isArray(bg)||bg.length!==2||!Array.isArray(all)||all.length!==2||!styled?.nodes?.length) return {error:'Invalid beautify result'};
          const replacement = await api.htmlToPptx([page('美化后的页面')],900,'replace_at',1);
          if(replacement.error) return replacement;
          const reopened = await api.openPptxPath(first.path,900);
          const hasTitle = slide => slide.nodes.some(n=>n.text?.lines.flatMap(l=>l.runs.map(r=>r.text)).join('')==='美化后的页面');
          const replaced = !replacement.slides && hasTitle(replacement.updatedSlide) && reopened.slides.length===2 &&
            hasTitle(reopened.slides[1]) && reopened.slides[0].nodes.some(n=>n.type==='picture');
          return { path:first.path, quickMs, replaced, first:one.slides.length, both:both.slides.length, illustrated:both.slides[0].nodes.some(n=>n.type==='picture' && n.dataUrl?.startsWith('data:image/')), editable:both.slides[1].nodes.some(n=>n.text?.lines.flatMap(l=>l.runs.map(r=>r.text)).join('')==='第二张测试页') };
          """, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        XCTAssertNil(outcome?["error"], String(describing: outcome))
        let path = try XCTUnwrap(outcome?["path"] as? String)
        defer { try? FileManager.default.removeItem(atPath: path) }
        XCTAssertEqual(outcome?["first"] as? Int, 1)
        XCTAssertEqual(outcome?["both"] as? Int, 2)
        print("Quick design milliseconds:", outcome?["quickMs"] ?? "missing")
        XCTAssertEqual(outcome?["replaced"] as? Bool, true)
        XCTAssertEqual(outcome?["editable"] as? Bool, true)
        XCTAssertEqual(outcome?["illustrated"] as? Bool, true)
        host.newSession("slides", path: path)
        let ui = try XCTUnwrap(host.active)
        for _ in 0..<120 {
            if (try? await ui.webView.evaluateJavaScript("!!document.querySelector('[data-tip*=美化],[data-tip*=Beautify]')")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let result = try await ui.webView.callAsyncJavaScript("""
            const wait = () => new Promise(r=>setTimeout(r,40));
            const api=window.slidesApi;
            let calls=0, moved=false, retained=false;
            api.aiStream=async req=>{
              calls++;
              const respond=(type,extra)=>window.__iosEvent({channel:'ai:stream-chunk',args:[{requestId:req.requestId,type,...extra}]});
              respond('delta',{text:JSON.stringify({boxes:[[0,80,90,220,100]]})});
              respond('done',{}); return true;
            };
            const apply=api.quickDesign;
            api.quickDesign=async op=>{
              const slide=await apply(op);
              moved=slide.nodes.some(n=>Math.abs(n.box.x-80)<1 && Math.abs(n.box.y-90)<1);
              retained=slide.nodes.some(n=>n.type==='picture') && slide.nodes.some(n=>n.text?.lines.length);
              return slide;
            };
            let trigger;
            for(let i=0;i<150;i++){
              trigger=[...document.querySelectorAll('button[data-tip]')].find(b=>/美化|Beautify/i.test(b.dataset.tip)&&!b.disabled);
              if(trigger && (await api.getRenderSlides())?.length===2) break;
              await wait();
            }
            trigger?.click();
            for(let i=0;i<100&&!document.querySelector('.beautify-apply');i++) await wait();
            const button=[...document.querySelectorAll('.beautify-apply')].find(b=>/重新排版|Redesign/.test(b.innerText));
            if(!button) return 'missing redesign action '+trigger?.dataset.tip+' '+document.querySelector('.ai-panel')?.innerText.slice(-110);
            button.click();
            for(let i=0;i<150&&!moved;i++) await wait();
            return calls===1&&moved&&retained?'passed':'requests='+calls+', moved='+moved+', retained='+retained;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? String, "passed")
        let imageResult = try await ui.webView.callAsyncJavaScript("""
            const api=window.slidesApi, wait=()=>new Promise(r=>setTimeout(r,50));
            let textCalls=0,imageCalls=0,genMs=0,insertMs=0,inserted=false;
            api.aiStream=async()=>{textCalls++; throw Error('unexpected text request')};
            const generate=async()=>({mime:'image/png',base64:'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC'});
            api.generateImage=async op=>{imageCalls++;const t=performance.now();try{return await generate(op)}finally{genMs=performance.now()-t}};
            const insert=api.insertImageUrl;
            api.insertImageUrl=async op=>{const t=performance.now();const r=await insert(op);insertMs=performance.now()-t;inserted=!!r;return r};
            const trigger=[...document.querySelectorAll('button[data-tip]')].find(b=>/AI 配图|AI Image/i.test(b.dataset.tip));
            if(!trigger) return {error:'missing AI image command'};
            trigger.click();
            for(let i=0;i<2400&&!inserted;i++){
              await wait();
              if(i>15&&!document.querySelector('.ai-stop-btn,.ipad-ai-progress,.ipad-ppt-stop')) break;
            }
            if(!inserted) return {error:document.querySelector('.ai-panel')?.innerText.slice(-200)};
            const picker=document.querySelector('.ipad-element-picker');
            if(!picker?.options[1]) return {error:'missing element picker'};
            const id=picker.options[1].value; picker.value=id; picker.dispatchEvent(new Event('change',{bubbles:true}));
            await wait();
            if(picker.value!==id) return {error:'element selection failed'};
            const wrap=document.querySelector('.stage-wrap'),scale=document.querySelector('.stage-scale');
            const before=getComputedStyle(scale).transform;
            function touch(name,points){
              const event=new Event(name,{bubbles:true,cancelable:true});
              Object.defineProperty(event,'touches',{value:points.map(x=>({clientX:x,clientY:290}))});
              wrap.dispatchEvent(event);
            }
            touch('touchstart',[450,550]); touch('touchmove',[425,575]); touch('touchend',[]);
            await new Promise(r=>setTimeout(r,250));
            if(getComputedStyle(scale).transform===before) return {error:'pinch zoom failed'};
            const stage=window.Konva?.stages.find(s=>s.container().closest('.stage-scale')&&s.findOne('Transformer'));
            const selected=stage?.findOne('Transformer')?.nodes()[0];
            if(!selected) return {error:'missing selection handles'};
            const old=(await api.getRenderSlides())[0].nodes.find(n=>n.sourceId===id);
            selected.fire('transformstart'); selected.scaleX(1.25); selected.scaleY(1.25); selected.fire('transformend');
            let resized=false;
            for(let i=0;i<60;i++){
              await wait();
              const after=(await api.getRenderSlides())[0].nodes.find(n=>n.sourceId===id);
              if(Math.abs(after.box.w-old.box.w*1.25)<0.1 && Math.abs(after.box.h-old.box.h*1.25)<0.1){resized=true;break}
            }
            if(!resized) return {error:'released selection did not keep new size'};
            const order=document.querySelector('select[aria-label="对象层级"]');
            if(!order || order.disabled) return {error:'missing layer control'};
            order.value='front'; order.dispatchEvent(new Event('change',{bubbles:true}));
            let moved=false;
            for(let i=0;i<60;i++){
              await wait();
              const nodes=(await api.getRenderSlides())[0].nodes.filter(n=>!n.decoration);
              if(nodes.at(-1)?.sourceId===id){moved=true;break}
            }
            if(!moved) return {error:'bring to front failed'};
            await api.save();
            const deck=await api.openPptxPath(path,900);
            return {textCalls,imageCalls,genMs,insertMs,pictures:deck.slides[0].nodes.filter(n=>n.type==='picture'&&n.dataUrl).length};
            """, arguments: ["path":path], in: nil, contentWorld: .page) as? [String:Any]
        XCTAssertNil(imageResult?["error"], String(describing:imageResult))
        XCTAssertEqual(imageResult?["imageCalls"] as? Int, 1)
        XCTAssertEqual(imageResult?["textCalls"] as? Int, 0)
        XCTAssertEqual(imageResult?["pictures"] as? Int, 2)
        print("Illustration milliseconds", imageResult?["genMs"] ?? "-", imageResult?["insertMs"] ?? "-")

    }
}
