import XCTest
import UIKit
import WebKit
@testable import ZenOfficeiPad

final class WebEditorTests: XCTestCase {
    @MainActor private func verifyInsertionCaret(_ session: EditorSession) async throws {
        let passed = try await session.webView.callAsyncJavaScript("""
          const el=document.querySelector('.editor-scroll .ProseMirror');
          const target=el.querySelector('p,h1,h2,h3');
          const text=document.createTreeWalker(target, NodeFilter.SHOW_TEXT).nextNode();
          if(!text || text.length<2)throw Error('missing text fixture');
          el.focus();
          const selection=getSelection();
          async function settle(){await new Promise(requestAnimationFrame);await new Promise(requestAnimationFrame)}
          for(const offset of [0,2]){
            selection.collapse(text,offset);await settle();target.scrollIntoView({block:'nearest'});await settle();
            const cursor=document.querySelector('.ipad-editor-caret');
            const actual=cursor?.getBoundingClientRect(),expected=selection.getRangeAt(0).getBoundingClientRect();
            if(!actual || actual.height<2 || actual.width<2 || Math.abs(actual.left-expected.left)>1)throw Error('caret missing at '+offset+' actual='+JSON.stringify(actual)+' expected='+JSON.stringify(expected)+' active='+document.activeElement.className+' hidden='+cursor?.hidden+' text='+text.textContent+' scroller='+JSON.stringify(el.closest('.editor-scroll').getBoundingClientRect()));
          }
          selection.extend(text,0);await settle();
          if(!document.querySelector('.ipad-editor-caret').hidden)throw Error('caret remained on range');
          const paragraph=text.parentElement.closest('p,h1,h2,h3,h4,h5,h6');
          const box=paragraph.getBoundingClientRect(), paper=el.closest('.editor-scroll');
          const at={clientX:box.right+2,clientY:box.top+box.height/2,bubbles:true,cancelable:true};
          paper.dispatchEvent(new PointerEvent('pointerdown',{...at,button:0,pointerType:'touch',isPrimary:true,pointerId:4}));
          paper.dispatchEvent(new MouseEvent('click',{...at,detail:1}));await settle();
          if(!selection.isCollapsed || !paragraph.contains(selection.anchorNode)) throw Error('paper tap missed paragraph');
          document.execCommand('insertText',false,'测');await settle();
          return paragraph.textContent.includes('测') && !document.querySelector('.ipad-editor-caret').hidden;
          """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(passed as? Bool, true)
    }

    @MainActor func testMarkdownEditorWritesEditsBackToImportedFile() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let file = host.store.unique("iPad 编辑保存验收.md")
        _ = try host.store.write(file.path, data: Data("# 初始内容".utf8))
        defer { try? FileManager.default.removeItem(at: file) }
        host.newSession("markdown", path: file.path)
        let session = try XCTUnwrap(host.active)
        var ready = false
        for _ in 0..<100 {
            ready = (try? await session.webView.evaluateJavaScript("Boolean(document.querySelector('.ProseMirror')?.textContent.includes('初始内容'))")) as? Bool ?? false
            if ready { break }; try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(ready)
        guard ready else { return }
        try await verifyInsertionCaret(session)
        _ = try await session.webView.callAsyncJavaScript("document.querySelector('.ProseMirror').focus(); document.execCommand('selectAll'); document.execCommand('insertText', false, 'iPad 保存回读测试'); await new Promise(resolve => requestAnimationFrame(resolve)); return true;", arguments: [:], in: nil, contentWorld: .page)
        session.event("markdown:save-request", ["save"])
        var saved = false
        for _ in 0..<50 {
            saved = (try? String(contentsOf: file, encoding: .utf8).contains("iPad 保存回读测试")) ?? false
            if saved { break }; try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(saved, "The imported file must contain the edited document, not just the original bytes")
    }

    @MainActor func testInsertMermaidFromRibbon() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let file = host.store.unique("流程图验收.md")
        _ = try host.store.write(file.path, data: Data("正文".utf8))
        defer { try? FileManager.default.removeItem(at: file) }
        host.newSession("markdown", path: file.path)
        let session = try XCTUnwrap(host.active)
        for _ in 0..<120 {
            if (try? await session.webView.evaluateJavaScript("!!document.querySelector('.ProseMirror')")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let waitScript = """
          async function waitFor(selector) {
            for(let i=0;i<120;i++){
              const el=document.querySelector(selector);
              if(el && !el.disabled) return el;
              await new Promise(r=>setTimeout(r,100))
            }
            throw Error(selector+' unavailable: '+(document.querySelector('.md-mermaid-error')?.textContent||''))
          }
          """
        _ = try await session.webView.callAsyncJavaScript(waitScript + """
          ;(await waitFor('button[data-tip*="Pretty Mermaid"]')).click(); return true
          """, arguments: [:], in: nil, contentWorld: .page)
        print("Mermaid dialog opened")
        _ = try await session.webView.callAsyncJavaScript(waitScript + """
          ;await waitFor('.md-mermaid-dialog .md-mermaid-preview svg');return true
          """, arguments: [:], in: nil, contentWorld: .page)
        print("Mermaid preview rendered")
        let outcome = try await session.webView.callAsyncJavaScript(waitScript + """

          await waitFor('.md-mermaid-dialog .md-mermaid-preview svg');
          const button=await waitFor('.md-mermaid-dialog .md-modal-actions .btn-primary');
          const r=button.getBoundingClientRect();
          const visible=button.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));
          button.click();
          await waitFor('.ProseMirror .md-mermaid-preview svg');
          return visible;
          """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(outcome as? Bool, true, "Insert button must be reachable on opening the dialog")
        host.saveDocument()
        for _ in 0..<50 {
            if try String(contentsOf: file, encoding: .utf8).contains("```mermaid") { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("Saved Markdown should contain the Mermaid fence")
    }

    @MainActor func testWordPictureTouchResizeWrapAndReopen() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "15-mixed-content", withExtension: "docx"))
        let original = try Data(contentsOf: fixture)
        let file = host.store.unique("Word 图片触控验收.docx")
        _ = try host.store.write(file.path, data: original)
        defer { try? FileManager.default.removeItem(at: file) }
        func waitForDocument(_ session: EditorSession) async throws {
            for _ in 0..<120 {
                if (try? await session.webView.evaluateJavaScript("!!document.querySelector('.editor-scroll .ProseMirror table')")) as? Bool == true { return }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            XCTFail("Word fixture did not load")
        }
        let setup = """
          const wait=async fn=>{for(let i=0;i<100;i++){const value=fn();if(value)return value;await new Promise(r=>setTimeout(r,80))}throw Error('timed out: '+fn)};
          const root=await wait(()=>document.querySelector('.editor-scroll .ProseMirror')?.querySelector('table')?.closest('.ProseMirror'));
          const editor=root.editor;
          """
        host.newSession("docs", path: file.path)
        let session = try XCTUnwrap(host.active)
        try await waitForDocument(session)
        let result = try await session.webView.callAsyncJavaScript(setup + """
          ;const base64='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC';
          editor.commands.insertContentAt(0,{type:'docProtected',attrs:{blockType:'image',imageWidthPx:96,imageHeightPx:64,imageDataUrl:'data:image/png;base64,'+base64,genImage:{base64,mime:'image/png',widthPx:96,heightPx:64}}});
          const fire=(el,name,x)=>el.dispatchEvent(new PointerEvent(name,{pointerId:12,pointerType:'touch',button:0,isPrimary:true,clientX:x,bubbles:true,cancelable:true}));
          fire(root.querySelector('.doc-protected-img'),'pointerdown',100);fire(window,'pointerup',100);
          const visibleButton=label=>{const b=document.querySelector('button[aria-label="'+label+'"]'); if(!b)return;const r=b.getBoundingClientRect();return r.width>=44 && r.height>=44 && document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)===b && b};
          const handle=await wait(()=>visibleButton('等比缩放图片'));
          await wait(()=>document.querySelector('select[aria-label="图片层级"]'));
          for(const end of ['pointercancel','pointerup']){
            fire(handle,'pointerdown',100);fire(window,'pointermove',148);
            await wait(()=>document.querySelector('.ipad-picture-drag-outline'));
            if(getComputedStyle(root.querySelector('.doc-img-wrap')).visibility!=='hidden')throw Error('duplicate visible image');
            fire(window,end,148);
            if(document.querySelector('.ipad-picture-drag-outline,.ipad-picture-drag-source'))throw Error('stale drag preview');
          }
          const size=editor.state.selection.node?.attrs;
          if(!(size?.imageWidthPx>96) || Math.abs(size.imageWidthPx*2/3-size.imageHeightPx)>1)throw Error('resize or selection lost: '+size?.imageWidthPx+' x '+size?.imageHeightPx);
          const wrap=document.querySelector('select[aria-label="图片层级"]').previousElementSibling;
          wrap.value='behind';wrap.dispatchEvent(new Event('change',{bubbles:true}));
          await wait(()=>root.querySelector('.img-wrap-behind'));
          editor.commands.setTextSelection(editor.state.doc.content.size-1);
          Array.from(document.querySelectorAll('button')).find(b=>b.textContent==='选择图片').click();
          await wait(()=>root.querySelector('.img-wrap-behind.ProseMirror-selectednode'));
          const move=await wait(()=>visibleButton('移动图片'));
          fire(move,'pointerdown',140);fire(window,'pointermove',182);fire(window,'pointerup',182);
          if(!(editor.state.selection.node?.attrs.imageOffsetXEmu>0))throw Error('image did not move');
          return size.imageWidthPx;
          """, arguments: [:], in: nil, contentWorld: .page)
        let width = try XCTUnwrap(result as? Int)
        host.saveDocument()
        for _ in 0..<80 {
            if try Data(contentsOf: file) != original { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        host.newSession("docs", path: file.path)
        let reopened = try XCTUnwrap(host.active)
        try await waitForDocument(reopened)
        let saved = try await reopened.webView.callAsyncJavaScript(setup + """
          ;let picture;editor.state.doc.descendants(node=>{if(node.attrs.blockType==='image')picture=node.attrs});
          return picture?.imageWrap==='behind' && picture.imageWidthPx===width && picture.imageOffsetXEmu>0;
          """, arguments: ["width":width], in: nil, contentWorld: .page)
        XCTAssertEqual(saved as? Bool, true)
    }

    @MainActor func testWordMultiplePicturesSurviveSave() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource:"15-mixed-content",withExtension:"docx"))
        let original = try Data(contentsOf:fixture)
        let file = host.store.unique("多图保存验收.docx")
        _ = try host.store.write(file.path,data:original)
        defer {try? FileManager.default.removeItem(at:file)}
        func open() async throws -> EditorSession {
            host.newSession("docs",path:file.path)
            let session = try XCTUnwrap(host.active)
            for _ in 0..<120 {
                if (try? await session.webView.evaluateJavaScript("!!document.querySelector('.editor-scroll .ProseMirror table')")) as? Bool == true {return session}
                try await Task.sleep(nanoseconds:100_000_000)
            }
            throw NSError(domain:"Word fixture",code:1)
        }
        let session = try await open()
        let query = "const root=document.querySelector('.editor-scroll .ProseMirror');const ed=root.editor;const pictures=()=>{const a=[];ed.state.doc.descendants((n,pos)=>{if(n.attrs.blockType==='image')a.push({pos,src:n.attrs.imageDataUrl})});return a};"
        let expected = try await session.webView.callAsyncJavaScript(query + """
          const canvas=document.createElement('canvas');canvas.width=canvas.height=8;
          const ctx=canvas.getContext('2d');
          async function paste(colors,count){
            const dt=new DataTransfer();
            for(const color of colors){
              ctx.fillStyle=color;ctx.fillRect(0,0,8,8);
              const blob=await new Promise(r=>canvas.toBlob(r));
              dt.items.add(new File([blob],color+'.png',{type:'image/png'}));
            }
            const evt=new Event('paste',{bubbles:true,cancelable:true});
            Object.defineProperty(evt,'clipboardData',{value:dt});root.dispatchEvent(evt);
            for(let i=0;i<100 && pictures().length!==count;i++)await new Promise(r=>setTimeout(r,50));
            if(pictures().length!==count)throw Error('expected '+count+' images; found '+pictures().length);
          }
          ed.commands.focus();await paste(['red'],1);
          ed.commands.setNodeSelection(pictures()[0].pos);await paste(['blue','green'],3);
          const urls=pictures().map(p=>p.src);if(new Set(urls).size!==3)throw Error('duplicate image');
          return urls;
          """,arguments:[:],in:nil,contentWorld:.page)
        let urls = try XCTUnwrap(expected as? [String])
        host.saveDocument()
        for _ in 0..<100 {
            if try Data(contentsOf:file) != original {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        let reopened = try await open()
        let actual = try await reopened.webView.callAsyncJavaScript(query+"return pictures().map(p=>p.src)",arguments:[:],in:nil,contentWorld:.page)
        XCTAssertEqual(actual as? [String],urls)
    }

    @MainActor func testWordLayoutReadingAndInspection() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "15-mixed-content", withExtension: "docx"))
        let data = try Data(contentsOf: fixture)
        let file = host.store.unique("混排阅读验证.docx")
        _ = try host.store.write(file.path, data: data)
        defer { try? FileManager.default.removeItem(at: file) }
        host.newSession("docs", path: file.path)
        let web = try XCTUnwrap(host.active).webView
        var status = ""
        for _ in 0..<150 {
            status = (try? await web.evaluateJavaScript("document.querySelector('.word-layout-reader output')?.textContent || ''")) as? String ?? ""
            if status.contains("/ 4") || status.contains("失败") { break }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        XCTAssertTrue(status.contains("/ 4"), status)
        let assets = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("dist/modules/docs/assets")
        let inspector = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: assets.path).first { $0.hasPrefix("inspect-") && $0.hasSuffix(".js") })
        let result = try await web.callAsyncJavaScript("""
            const {inspectWordLayout} = await import('./assets/' + inspector);
            const bytes = Uint8Array.from(atob(encoded), c=>c.charCodeAt(0));
            const result = await Promise.race([inspectWordLayout(bytes, 1),new Promise((_,reject)=>setTimeout(()=>reject(Error('layout timeout')),20000))]);
            const canvas=document.querySelector('f-office-docs')?.shadowRoot?.querySelector('canvas');
            const ink=canvas?.getContext('2d').getImageData(0,0,canvas.width,canvas.height).data.some((v,i,a)=>i%4===0 && v<160 && a[i+3]>0);
            document.querySelector('.read-exit').click();
            await new Promise(requestAnimationFrame);
            const editor = document.querySelector('.editor-scroll .ProseMirror[contenteditable=true]')?.editor;
            if (!editor || !ink || result.pageCount!==4 || !result.pageText || result.signatures.length!==4) return false;
            editor.commands.insertContentAt(1,'未保存的排版验证');
            const button = label => [...document.querySelectorAll('button')].find(b=>b.textContent.trim()===label);
            button('视图').click();
            await new Promise(requestAnimationFrame);
            button('阅读视图').click();
            for(let i=0;i<120;i++){
              const reader=document.querySelector('f-office-docs')?.shadowRoot;
              if(reader?.textContent.includes('未保存的排版验证'))return true;
              await new Promise(resolve=>setTimeout(resolve,100));
            }
            throw Error('新内容未出现在阅读层');
            """, arguments:["inspector":inspector,"encoded":data.base64EncodedString()], in:nil, contentWorld:.page)
        XCTAssertEqual(result as? Bool, true)
    }

    @MainActor func testWordArtGlyphBounds() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource:"15-mixed-content",withExtension:"docx"))
        let file = host.store.unique("艺术字验收.docx")
        let source = try Data(contentsOf:fixture)
        _ = try host.store.write(file.path,data:source)
        defer { try? FileManager.default.removeItem(at:file) }
        func open() async throws -> EditorSession {
            host.newSession("docs",path:file.path)
            let session = try XCTUnwrap(host.active)
            for _ in 0..<120 {
                if (try? await session.webView.evaluateJavaScript("!!document.querySelector('.editor-scroll .ProseMirror table')")) as? Bool == true { return session }
                try await Task.sleep(nanoseconds:100_000_000)
            }
            throw NSError(domain:"Word fixture",code:1)
        }
        let session = try await open()
        let visible = try await session.webView.callAsyncJavaScript("""
          const editor = document.querySelector('.editor-scroll .ProseMirror').editor;
          const wait = async fn => {
            for (let i=0;i<100;i++) { const result=fn(); if(result)return result; await new Promise(r=>setTimeout(r,30)); }
            throw Error('missing '+fn);
          };
          const button = label => [...document.querySelectorAll('button')].find(b=>b.textContent.trim()===label);
          (await wait(()=>button('插入'))).click();
          (await wait(()=>document.querySelector('button[title="插入艺术字"]'))).click();
          (await wait(()=>document.querySelectorAll('.wordart-cell')[5])).click();
          const box = await wait(()=>editor.view.dom.querySelector('.doc-wordart'));
          let pos;
          editor.state.doc.descendants((node,p)=>{if(node.attrs.textboxes?.[0]?.wordArtId)pos=p});
          editor.commands.setNodeSelection(pos);
          (await wait(()=>button('编辑艺术字'))).click();
          const input = await wait(()=>box.querySelector('.doc-textbox-editor[contenteditable=true]'));
          input.editor.commands.selectAll();
          document.execCommand('insertText',false,'春日来信');
          (await wait(()=>button('应用艺术字'))).click();
          await wait(()=>editor.state.doc.nodeAt(pos).attrs.textboxes[0].paras[0].runs[0].text==='春日来信');
          const text = box.querySelector('.doc-textbox-para');
          const range = document.createRange();
          range.selectNodeContents(text);
          const glyph = range.getBoundingClientRect();
          const frame = box.getBoundingClientRect();
          return glyph.height > 20 && glyph.top >= frame.top - 1 && glyph.bottom <= frame.bottom + 1
            && getComputedStyle(box).overflowY === 'visible';
          """,arguments:[:],in:nil,contentWorld:.page)
        XCTAssertEqual(visible as? Bool, true)
        host.saveDocument()
        for _ in 0..<100 {
            if try Data(contentsOf:file) != source { break }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        let reopened = try await open()
        let styled = try await reopened.webView.evaluateJavaScript("""
          (() => {
            const run = document.querySelector('.doc-wordart [data-doc-style]');
            return run?.textContent === '春日来信' && parseFloat(getComputedStyle(run).webkitTextStrokeWidth) > 0;
          })()
          """)
        XCTAssertEqual(styled as? Bool, true)
    }

    @MainActor func testWordShapeGroupRoundtrip() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource:"15-mixed-content",withExtension:"docx"))
        let file = host.store.unique("形状组合验收.docx")
        let source = try Data(contentsOf:fixture)
        _ = try host.store.write(file.path,data:source)
        defer { try? FileManager.default.removeItem(at:file) }
        func open() async throws -> EditorSession {
            host.newSession("docs",path:file.path)
            let session = try XCTUnwrap(host.active)
            for _ in 0..<120 {
                if (try? await session.webView.evaluateJavaScript("!!document.querySelector('.editor-scroll .ProseMirror table')")) as? Bool == true { return session }
                try await Task.sleep(nanoseconds:100_000_000)
            }
            throw NSError(domain:"Word fixture",code:1)
        }
        let session = try await open()
        let result = try await session.webView.callAsyncJavaScript("""
          const ed=document.querySelector('.editor-scroll .ProseMirror').editor;
          const wait=async fn=>{for(let i=0;i<100;i++){const v=fn();if(v)return v;await new Promise(r=>setTimeout(r,50))}throw Error('missing '+fn)};
          for(const prst of ['ellipse','diamond']){
            const xml='<w:p><w:r><w:drawing><wp:inline><wp:extent cx="762000" cy="381000"/><a:graphic><a:graphicData><wps:wsp><wps:cNvSpPr/><wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="762000" cy="381000"/></a:xfrm><a:prstGeom prst="'+prst+'"><a:avLst/></a:prstGeom></wps:spPr><wps:txbx><w:txbxContent><w:p/></w:txbxContent></wps:txbx><wps:bodyPr/></wps:wsp></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>';
            ed.commands.insertContentAt(0,{type:'docProtected',attrs:{blockType:'passthrough',genXml:prst==='diamond'?xml.replace('<w:p/>','<w:p><w:r><w:t>保留文字</w:t></w:r></w:p>'):xml,label:prst,textboxes:[{prst,widthPx:80,heightPx:40,paras:prst==='diamond'?[{runs:[{text:'保留文字'}]}]:[]}]}});
          }
          const button=label=>[...document.querySelectorAll('button')].find(b=>b.textContent===label);
          button('多选形状').click();
          const panel=await wait(()=>document.querySelector('.ipad-shape-selection'));
          panel.querySelector('input').click();await new Promise(requestAnimationFrame);
          const second=ed.view.dom.querySelectorAll('.doc-textbox')[1];
          const tap=()=>{for(const type of ['pointerdown','pointerup'])second.dispatchEvent(new PointerEvent(type,{pointerType:'touch',isPrimary:true,button:0,bubbles:true,cancelable:true}))};
          tap(); await wait(()=>panel.querySelectorAll('input:checked').length===2);
          tap(); await wait(()=>panel.querySelectorAll('input:checked').length===1);
          button('清空选择').click();await wait(()=>panel.querySelectorAll('input:checked').length===0);
          tap();await wait(()=>panel.querySelectorAll('input:checked').length===1);
          button('退出多选').click();await wait(()=>!document.querySelector('.ipad-shape-selection') && !document.querySelector('.ipad-shape-picked'));
          button('多选形状').click();const reopenedPanel=await wait(()=>document.querySelector('.ipad-shape-selection'));
          reopenedPanel.querySelector('input').click();await new Promise(requestAnimationFrame);tap();
          await wait(()=>reopenedPanel.querySelectorAll('input:checked').length===2);
          button('组合所选形状').click();
          await wait(()=>ed.state.selection.node?.attrs.shapeGroup);
          const before=ed.state.selection.node.attrs.imageWidthPx;
          const resize=await wait(()=>document.querySelector('[aria-label="等比缩放形状"]'));
          function pointer(el,type,x){el.dispatchEvent(new PointerEvent(type,{pointerId:7,isPrimary:true,button:0,pointerType:'touch',clientX:x,clientY:120,bubbles:true,cancelable:true}))}
          const groupFrame=()=>ed.view.nodeDOM(ed.state.selection.from).querySelector('.doc-shape-frame');
          const originalWidth=groupFrame().getBoundingClientRect().width;
          for(const end of ['pointercancel','pointerup']){
            pointer(resize,'pointerdown',120);pointer(window,'pointermove',170);
            await wait(()=>groupFrame().getBoundingClientRect().width>originalWidth+1);
            if(getComputedStyle(groupFrame()).visibility==='hidden')throw Error('shape hidden while resizing');
            pointer(window,end,170);
            const now=groupFrame().getBoundingClientRect().width;
            if(end==='pointercancel' && Math.abs(now-originalWidth)>1)throw Error('cancel did not restore dimensions');
            if(end==='pointerup' && now<=originalWidth+1)throw Error('released shape snapped back');
          }
          if(!(ed.state.selection.node.attrs.imageWidthPx>before)) throw Error('group resize failed');
          const wrap=document.querySelector('[aria-label="形状文字环绕"]');
          wrap.value='behind';wrap.dispatchEvent(new Event('change',{bubbles:true}));
          return ed.state.selection.node?.attrs.textboxes.length;
          """,arguments:[:],in:nil,contentWorld:.page)
        XCTAssertEqual(result as? Int,2)
        host.saveDocument()
        for _ in 0..<100 {
            if try Data(contentsOf:file) != source {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        let reopened = try await open()
        let saved = try await reopened.webView.evaluateJavaScript("(()=>{let found=false;document.querySelector('.editor-scroll .ProseMirror').editor.state.doc.descendants(n=>{if(n.attrs.shapeGroup && n.attrs.textboxes.length===2 && n.attrs.imageWrap==='behind')found=true});return found})()")
        XCTAssertEqual(saved as? Bool,true)
        let groupedBytes = try Data(contentsOf:file)
        _ = try await reopened.webView.callAsyncJavaScript("""
          const ed=document.querySelector('.editor-scroll .ProseMirror').editor;
          let at;ed.state.doc.descendants((n,p)=>{if(n.attrs.shapeGroup)at=p});
          ed.commands.setNodeSelection(at);
          const button=()=>[...document.querySelectorAll('button')].find(b=>b.textContent==='取消组合');
          for(let i=0;i<80&&!button();i++)await new Promise(r=>setTimeout(r,50));
          const before=[...ed.view.nodeDOM(at).querySelectorAll('.doc-textbox')].map(e=>e.getBoundingClientRect());
          button().click();
          const assertSplit=()=>{
            const parts=[];ed.state.doc.descendants((n,p)=>{if(n.attrs.textboxes?.length)parts.push([n,p])});
            if(parts.length!==2 || parts.some(([n])=>n.attrs.shapeGroup || n.attrs.imageWrap!=='behind'))throw Error('split failed');
            parts.forEach(([,p],i)=>{const r=ed.view.nodeDOM(p).querySelector('.doc-textbox').getBoundingClientRect(), old=before[i];
              if(['width','height','left','top'].some(k=>Math.abs(r[k]-old[k])>3)) throw Error('geometry '+i+' '+JSON.stringify(r)+' vs '+JSON.stringify(old))});
          };
          assertSplit();ed.commands.undo();
          if(!ed.state.doc.nodeAt(at)?.attrs.shapeGroup)throw Error('undo failed');
          ed.commands.redo();assertSplit();return true;
          """,arguments:[:],in:nil,contentWorld:.page)
        host.saveDocument()
        for _ in 0..<80 {
            if try Data(contentsOf:file) != groupedBytes {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        let split = try await open()
        let count = try await split.webView.evaluateJavaScript("(()=>{let count=0;document.querySelector('.editor-scroll .ProseMirror').editor.state.doc.descendants(n=>{if(!n.attrs.shapeGroup && n.attrs.textboxes?.length===1 && n.attrs.imageWrap==='behind')count++});return count})()")
        XCTAssertEqual(count as? Int,2)
        let text = try await split.webView.evaluateJavaScript("document.querySelector('.editor-scroll .ProseMirror').textContent.includes('保留文字')")
        XCTAssertEqual(text as? Bool,true)
        let beforeEditing = try Data(contentsOf:file)
        _ = try await split.webView.callAsyncJavaScript("""
          const ed=document.querySelector('.editor-scroll .ProseMirror').editor;
          const parts=[];ed.state.doc.descendants((n,pos)=>{if(n.attrs.textboxes?.length)parts.push(pos)});
          ed.commands.setNodeSelection(parts[0]);
          const wait=async fn=>{for(let i=0;i<100;i++){const v=fn();if(v)return v;await new Promise(r=>setTimeout(r,50))}throw Error('missing '+fn)};
          const single=()=>ed.view.nodeDOM(parts[0]).querySelector('.doc-shape-frame');
          const oldWidth=single().getBoundingClientRect().width;
          const handle=await wait(()=>document.querySelector('[aria-label="等比缩放形状"]'));
          function drag(el,type,x){el.dispatchEvent(new PointerEvent(type,{pointerId:15,isPrimary:true,button:0,pointerType:'touch',clientX:x,clientY:120,bubbles:true,cancelable:true}))}
          drag(handle,'pointerdown',100);drag(window,'pointermove',160);
          await wait(()=>single().getBoundingClientRect().width>oldWidth+1);
          const liveWidth=single().getBoundingClientRect().width;
          drag(window,'pointerup',160);
          if(Math.abs(single().getBoundingClientRect().width-liveWidth)>2)throw Error('single shape frame not committed immediately');
          const order=await wait(()=>document.querySelector('[aria-label="形状层级"]'));
          for(const direction of ['front','backward','forward','back','front']){
            order.value=direction;order.dispatchEvent(new Event('change',{bubbles:true}));
            const ranks=parts.map(p=>ed.state.doc.nodeAt(p).attrs.imageLayer);
            const shouldFront=['front','forward'].includes(direction);
            if((ranks[0]>ranks[1])!==shouldFront)throw Error('wrong shape order '+direction);
          }
          ed.commands.setNodeSelection(parts[1]);
          (await wait(()=>[...document.querySelectorAll('button')].find(b=>b.textContent==='编辑形状文字' && !b.disabled))).click();
          await wait(()=>document.activeElement?.classList.contains('doc-textbox-editor'));
          const input=document.activeElement;
          const paragraph=input.querySelector('.doc-textbox-para');
          const frame=input.closest('.doc-textbox').getBoundingClientRect();
          const line=paragraph.getBoundingClientRect();
          if(getComputedStyle(paragraph).textAlign!=='center' || line.height<2 || Math.abs((line.top+line.bottom-frame.top-frame.bottom)/2)>5)throw Error('insertion line not centered: '+JSON.stringify(line)+' frame '+JSON.stringify(frame)+' align '+getComputedStyle(paragraph).textAlign);
          input.closest('.doc-textbox').scrollIntoView({block:'nearest'});
          await wait(()=>{const r=document.querySelector('.ipad-editor-caret')?.getBoundingClientRect(), f=input.closest('.doc-textbox').getBoundingClientRect();
            return r?.width>=2 && r.height>1 && Math.abs(r.left-(f.left+f.right)/2)<5 && Math.abs((r.top+r.bottom-f.top-f.bottom)/2)<6});
          const align=await wait(()=>document.querySelector('[aria-label="形状文字对齐"]'));
          align.value='right';align.dispatchEvent(new Event('change',{bubbles:true}));
          const size=document.querySelector('[aria-label="形状文字字号"]');
          size.value='24';size.dispatchEvent(new Event('change',{bubbles:true}));
          await new Promise(requestAnimationFrame);
          const typed=document.execCommand('insertText',false,'新增标签');
          await new Promise(requestAnimationFrame);
          if(!input.editor?.state.doc.textContent.includes('新增标签'))throw Error('typing='+typed+' dom='+input.innerHTML+' editable='+input.isContentEditable+' sel='+getSelection().anchorNode?.nodeName+' sub='+input.editor?.state.doc.textContent);
          input.blur();
          await wait(()=>JSON.stringify(ed.state.doc.nodeAt(parts[1]).attrs.textboxes).includes('新增标签'));
          return true;
          """,arguments:[:],in:nil,contentWorld:.page)
        host.saveDocument()
        for _ in 0..<100 {
            if try Data(contentsOf:file) != beforeEditing {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        let edited = try await open()
        let verified = try await edited.webView.evaluateJavaScript("(()=>{const a=[];document.querySelector('.editor-scroll .ProseMirror').editor.state.doc.descendants(n=>{if(n.attrs.textboxes?.length)a.push(n.attrs)});return a.length===2 && a[0].imageLayer>a[1].imageLayer && a[1].textboxes[0].verticalAlign==='center' && a[1].textboxes[0].paras.some(p=>p.align==='right' && p.runs.some(r=>r.text.includes('新增标签') && r.sizeHalfPoints===48))})()")
        XCTAssertEqual(verified as? Bool,true)

    }

    @MainActor func testWordCaretOnPaperTap() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "15-mixed-content", withExtension: "docx"))
        let file = host.store.unique("光标位置验收.docx")
        _ = try host.store.write(file.path, data: Data(contentsOf: fixture))
        defer { try? FileManager.default.removeItem(at: file) }
        host.newSession("docs", path: file.path)
        let session = try XCTUnwrap(host.active)
        for _ in 0..<120 {
            if (try? await session.webView.evaluateJavaScript("!!document.querySelector('.editor-scroll .ProseMirror table')")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        _ = try await session.webView.evaluateJavaScript("document.querySelector('.editor-scroll .ProseMirror').editor.commands.setContent('<p>光标定位验收</p>')")
        try await Task.sleep(nanoseconds: 600_000_000)
        try await verifyInsertionCaret(session)
    }

    @MainActor func testWordEditReopensWithOriginalTable() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "15-mixed-content", withExtension: "docx"))
        let original = try Data(contentsOf: fixture)
        let file = host.store.unique("混合内容保存验收.docx")
        _ = try host.store.write(file.path, data: original)
        defer { try? FileManager.default.removeItem(at: file) }
        func waitForEditor(_ text: String) async throws {
            let session = try XCTUnwrap(host.active)
            for _ in 0..<120 {
                let value = try? await session.webView.callAsyncJavaScript("""
                    const editor = document.querySelector('.editor-scroll .ProseMirror');
                    return !!editor?.querySelector('table') && editor.textContent.includes(text)
                    """, arguments: ["text": text], in: nil, contentWorld: .page)
                if value as? Bool == true { return }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            XCTFail("Word editor did not display the expected table and text")
        }
        host.newSession("docs", path: file.path)
        try await waitForEditor("混合内容文档")
        let session = try XCTUnwrap(host.active)
        _ = try await session.webView.callAsyncJavaScript("""
            const editor = document.querySelector('.editor-scroll .ProseMirror');
            editor.focus();
            const range = document.createRange();
            range.selectNodeContents(editor.querySelector('p,h1,h2'));
            range.collapse(false);
            const selection = window.getSelection();
            selection.removeAllRanges(); selection.addRange(range);
            document.execCommand('insertText', false, '验收新增文字');
            await new Promise(requestAnimationFrame); return true;
            """, arguments: [:], in: nil, contentWorld: .page)
        host.saveDocument()
        for _ in 0..<60 {
            if try Data(contentsOf: file) != original { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertNotEqual(try Data(contentsOf: file), original)
        host.newSession("docs", path: file.path)
        try await waitForEditor("验收新增文字")
    }
}
