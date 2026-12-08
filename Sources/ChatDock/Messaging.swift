import Foundation
import WebKit

/// Reading conversations and sending messages inside the pages of the chat services.
///
/// Every operation runs `Messaging.script` in the isolated content world (the page can neither
/// see nor alter it) with `op` and `args`, and returns plain JSON. Each service has an adapter
/// that knows its conversation list, open conversation, message list and composer.
enum Messaging {
    enum Op: String {
        case list, open, read, compose, submit, clear, current
    }

    /// Runs one operation; adapter failures come back as `{error: {code, message}}`.
    @MainActor
    static func run(_ op: Op, service: String, args: [String: Any] = [:], in webView: WKWebView) async throws -> [String: Any] {
        let value = try await webView.callAsyncJavaScript(
            script, arguments: ["service": service, "op": op.rawValue, "args": args], in: nil, contentWorld: .defaultClient
        )
        guard let result = value as? [String: Any] else { throw ControlError("page_error", "Trang không trả lời.") }
        if let error = result["error"] as? [String: Any] {
            throw ControlError(error["code"] as? String ?? "page_error", error["message"] as? String ?? "Lỗi trong trang.")
        }
        return result
    }

    /// Async function body; `service`, `op` and `args` are its arguments.
    static let script = #"""
    const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
    const fold = (s) => String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '')
      .replace(/đ/g, 'd').replace(/Đ/g, 'D').toLowerCase().replace(/\s+/g, ' ').trim();
    const fail = (code, message) => { const error = new Error(message); error.code = code; throw error; };
    const waitFor = async (check, timeout = 8000, step = 120) => {
      const end = Date.now() + timeout;
      for (;;) {
        let value = null;
        try { value = check(); } catch (_) {}
        if (value) return value;
        if (Date.now() > end) return null;
        await sleep(step);
      }
    };
    const press = (element) => {
      const options = { bubbles: true, cancelable: true, view: window, button: 0, buttons: 1 };
      element.dispatchEvent(new PointerEvent('pointerdown', options));
      element.dispatchEvent(new MouseEvent('mousedown', options));
      element.dispatchEvent(new PointerEvent('pointerup', options));
      element.dispatchEvent(new MouseEvent('mouseup', options));
      element.dispatchEvent(new MouseEvent('click', options));
    };
    const key = (element, name, code, keyCode, extra = {}) => {
      for (const type of ['keydown', 'keypress', 'keyup']) {
        element.dispatchEvent(new KeyboardEvent(type, { key: name, code, keyCode, which: keyCode, bubbles: true, cancelable: true, ...extra }));
      }
    };
    const visible = (element) => {
      if (!element) return false;
      const box = element.getBoundingClientRect();
      return box.width > 0 && box.height > 0;
    };
    /// Text of an element as a person reads it: emoji images become their alt text, line breaks
    /// stay, and parts matching `skip` (timestamps, reactions…) are left out.
    const plain = (element, skip) => {
      if (!element) return '';
      let out = '';
      const walk = (node) => {
        if (node.nodeType === 3) { out += node.textContent; return; }
        if (node.nodeType !== 1) return;
        if (skip && node.matches(skip)) return;
        const tag = node.tagName;
        if (tag === 'IMG') { out += node.getAttribute('alt') || ''; return; }
        if (tag === 'BR') { out += '\n'; return; }
        if (tag === 'STYLE' || tag === 'SCRIPT' || tag === 'svg' || tag === 'SVG') return;
        const block = /^(DIV|P|LI)$/.test(tag) && out && !out.endsWith('\n');
        if (block) out += '\n';
        for (const child of node.childNodes) walk(child);
      };
      walk(element);
      return out.replace(/[ \t\u00a0]+/g, ' ').replace(/\n{3,}/g, '\n\n').trim();
    };
    const number = (text) => {
      const match = String(text || '').replace(/[.,\s]/g, '').match(/\d+/);
      return match ? parseInt(match[0], 10) : 0;
    };
    const attr = (element, name) => (element ? element.getAttribute(name) || '' : '');
    const textOf = (root, selector) => { const element = root && root.querySelector(selector); return element ? plain(element) : ''; };
    /// Icon names inside an element, from `data-icon` attributes and SVG titles.
    const icons = (root) => (root ? [...root.querySelectorAll('[data-icon], svg title')]
      .map((node) => (node.tagName.toLowerCase() === 'title' ? node.textContent : node.getAttribute('data-icon')) || '').join(' ') : '');

    const adapters = {
      zalo: {
        rows() {
          return [...document.querySelectorAll('#conversationList .msg-item')].map((element) => {
            const avatar = element.querySelector('img[data-ava-uid]');
            const cloud = attr(element, 'data-id') === 'div_TabMsg_ThrdChFileXFER';
            const name = textOf(element, '.conv-item-title__name .truncate, .conv-item-title__name');
            const badge = element.querySelector('.conv-action__unread-v2 .z-noti-badge__content');
            const unreadMark = element.querySelector('.z-conv-message.--unread');
            let unread = 0;
            if (badge) {
              const digits = (attr(badge, 'class').match(/fa-(\d)(_?plus)?/i) || []);
              unread = number(badge.textContent) || (digits[1] ? parseInt(digits[1], 10) : 1);
            } else if (unreadMark) unread = 1;
            return {
              element, target: element.querySelector('.conv-item') || element,
              id: cloud ? 'cloud' : avatar ? attr(avatar, 'data-ava-uid') : 'name:' + fold(name),
              name, preview: textOf(element, '.z-conv-message__preview-message'),
              time: textOf(element, '.preview-time'), unread,
              muted: !!element.querySelector('.conv__mute'), pinned: element.classList.contains('pinned'),
              group: !!(avatar && /^g/.test(attr(avatar, 'data-ava-uid'))) || !!element.querySelector('.community__conv-indicator'),
            };
          });
        },
        current() {
          const header = document.querySelector('#header');
          const name = textOf(header, '.header-title');
          if (!header || !name) return null;
          const avatar = header.querySelector('img[data-ava-uid]');
          const cloud = !!header.querySelector('[data-translate-inner="STR_SEND2ME_STATUS_TEXT_CLOUD"], [data-translate-inner*="CLOUD"]');
          return { id: cloud ? 'cloud' : avatar ? attr(avatar, 'data-ava-uid') : 'name:' + fold(name), name };
        },
        messages() {
          const list = [];
          let sender = '';
          let day = '';
          const current = this.current();
          const root = document.querySelector('#messageViewScroll');
          if (!root) return list;
          for (const element of root.querySelectorAll('.chat-date, .chat-item')) {
            if (element.classList.contains('chat-date')) { day = plain(element); sender = ''; continue; }
            const me = element.classList.contains('me');
            const named = textOf(element, '.message-sender-name-wrapper');
            if (named) sender = named;
            const frame = element.querySelector('.message-frame, [data-component="message-content-view"]');
            let text = textOf(element, '[data-component="text-container"]');
            if (!text) {
              if (element.querySelector('.link-message')) text = textOf(element, '.link-message__link-title') || '[Liên kết]';
              else if (element.querySelector('[class*="file-message"], .file-icon, [class*="file-info"]')) text = '[Tệp] ' + textOf(element, '[class*="file-name"], .file-info__name');
              else if (element.querySelector('[class*="sticker"]')) text = '[Nhãn dán]';
              else if (element.querySelector('img.zimg-el, [class*="img-msg"], [class*="photo"]')) text = '[Hình ảnh]';
              else if (element.querySelector('video, [class*="video"]')) text = '[Video]';
              else if (element.querySelector('[class*="voice"], audio')) text = '[Tin nhắn thoại]';
              else text = plain(frame || element, '.card-send-time, .message-reaction-container, .message-sender-name-wrapper, .floating-menu-wrapper').slice(0, 300) || '[Tin nhắn]';
            }
            list.push({
              id: (attr(frame, 'data-qid') || attr(element.querySelector('[id^="bb_msg_id_"]'), 'id').replace('bb_msg_id_', '')) || null,
              me, from: me ? 'Tôi' : (sender || (current && current.name) || ''), text,
              time: textOf(element, '.card-send-time__sendTime') || null, day: day || null,
            });
          }
          return list;
        },
        input: '#richInput',
        newline: 'shift-enter',
        async composer() {
          const input = document.querySelector(this.input);
          if (!input) return null;
          if (attr(input, 'contenteditable') !== 'true') {
            press(input);
            input.focus();
            await waitFor(() => attr(input, 'contenteditable') === 'true', 2000);
          }
          return input;
        },
        sendButton() {
          return [...document.querySelectorAll('#chatInput [data-translate-title="STR_SEND"], #chatInput .send-msg-btn, #chatInput [icon*="Send"], #chatInput [data-id="btn_Main_Send"]')].find(visible) || null;
        },
      },

      telegram: {
        rows() {
          return [...document.querySelectorAll('.chat-list .ListItem.Chat')].map((element) => {
            const link = element.querySelector('a.ListItem-button');
            const badge = element.querySelector('.ChatBadge.unread, .chat-badge-transition.shown');
            return {
              element, target: link || element,
              id: attr(link, 'href').replace(/^#/, '') || attr(element.querySelector('[data-peer-id]'), 'data-peer-id'),
              name: textOf(element, '.fullName'),
              preview: textOf(element, '.last-message'),
              time: textOf(element, '.LastMessageMeta .time'),
              unread: badge ? number(badge.textContent) || 1 : 0,
              muted: !!element.querySelector('.icon-muted'),
              pinned: !!element.querySelector('.icon-pinned-chat'),
              group: !element.classList.contains('private'),
            };
          });
        },
        current() {
          const id = location.hash.replace(/^#/, '').split('_')[0];
          const name = textOf(document.querySelector('.MiddleHeader'), '.fullName');
          return id && name ? { id, name } : null;
        },
        /// Saved Messages is rarely in the recent list; the main menu always has it.
        async openSaved() {
          const menu = document.querySelector('.LeftMainHeader .DropdownMenu button');
          if (!menu) return false;
          press(menu);
          const item = await waitFor(() => {
            const icon = document.querySelector('.MenuItem .icon-saved-messages');
            return icon && icon.closest('.MenuItem');
          }, 3000);
          if (!item) { press(menu); return false; }
          press(item);
          return true;
        },
        selfId() {
          try { const auth = JSON.parse(localStorage.getItem('user_auth') || 'null'); return auth && auth.id ? String(auth.id) : null; } catch (_) { return null; }
        },
        messages() {
          const list = [];
          const current = this.current();
          const root = document.querySelector('.MessageList .messages-container');
          if (!root) return list;
          for (const group of root.querySelectorAll('.message-date-group')) {
            const day = textOf(group, '.sticky-date, .message-date-header');
            for (const element of group.querySelectorAll('.Message, .ActionMessage')) {
              if (element.classList.contains('ActionMessage')) {
                list.push({ id: attr(element, 'data-message-id') || null, me: false, from: '', text: plain(element), time: null, day: day || null, system: true });
                continue;
              }
              const me = element.classList.contains('own');
              const holder = element.closest('.sender-group-container');
              const sender = textOf(element, '.sender-title') || textOf(holder, '.sender-title');
              let text = plain(element.querySelector('.text-content'), '.MessageMeta, .Reactions, .message-title, .reply-markup');
              if (!text) {
                if (element.querySelector('.File')) text = '[Tệp] ' + textOf(element, '.file-title');
                else if (element.querySelector('.media-inner video, .RoundVideo')) text = '[Video]';
                else if (element.querySelector('.media-inner, .Photo, .Album')) text = '[Hình ảnh]';
                else if (element.querySelector('.Audio, .Voice')) text = '[Tin nhắn thoại]';
                else if (element.querySelector('.sticker-media, .AnimatedSticker, .StickerView')) text = '[Nhãn dán]';
                else text = '[Tin nhắn]';
              }
              list.push({
                id: attr(element, 'data-message-id') || null, me,
                from: me ? 'Tôi' : (sender || (current && current.name) || ''),
                text, time: textOf(element, '.message-time') || null, day: day || null,
              });
            }
          }
          return list;
        },
        input: '#editable-message-text',
        newline: 'shift-enter',
        sendButton() {
          const button = document.querySelector('.Composer button.send, .Composer button.main-button');
          return button && !button.disabled && button.classList.contains('send') ? button : null;
        },
      },

      whatsapp: {
        rows() {
          return [...document.querySelectorAll('#pane-side [role="row"], #pane-side [role="listitem"]')].map((element) => {
            const title = element.querySelector('[data-testid="cell-frame-title"] span[title], [data-testid="cell-frame-title"] span');
            const name = attr(title, 'title') || plain(title);
            const status = element.querySelector('[data-testid="last-msg-status"]');
            const unreadBadge = [...element.querySelectorAll('[data-testid="cell-frame-secondary"] [role="gridcell"] span, [aria-label*="unread" i], [aria-label*="chưa đọc" i]')]
              .find((span) => /^\d+$/.test((span.textContent || '').trim()));
            const names = icons(element);
            return {
              element, target: element.querySelector('[data-testid="cell-frame-container"]') || element,
              id: name, name,
              preview: attr(status, 'title') || plain(status),
              time: textOf(element, '[data-testid="chat-list-timestamp"]'),
              unread: unreadBadge ? number(unreadBadge.textContent) : 0,
              muted: /mute/i.test(names),
              pinned: /pin/i.test(names),
              group: /group/i.test(names),
            };
          }).filter((row) => row.name);
        },
        current() {
          const title = document.querySelector('#main [data-testid="conversation-info-header-chat-title"], #main header span[dir="auto"][title]');
          const name = attr(title, 'title') || plain(title);
          return name ? { id: name, name } : null;
        },
        messages() {
          const list = [];
          const current = this.current();
          const area = (document.querySelector('#main') || document.body).getBoundingClientRect();
          const middle = (area.left + area.right) / 2;
          for (const element of document.querySelectorAll('#main [data-id]')) {
            const container = element.querySelector('[data-testid="msg-container"]');
            if (!container) {
              const note = element.querySelector('[data-testid="msg-notification-container"]');
              if (note) list.push({ id: attr(element, 'data-id') || null, me: false, from: '', text: plain(note), time: null, day: null, system: true });
              continue;
            }
            // Delivery ticks and the outgoing tail only appear on one's own bubbles, which also sit on the right.
            const box = container.getBoundingClientRect();
            const me = /tail-out|msg-(dblcheck|check|time)|ic-(read|delivered|sent|double-check|check|pending|clock)/i.test(icons(element))
              || !!element.closest('.message-out') || (box.width > 0 && (box.left + box.right) / 2 > middle + 40);
            const pre = attr(element.querySelector('[data-pre-plain-text]'), 'data-pre-plain-text');
            const parsed = pre.match(/^\[([^,\]]+),\s*([^\]]+)\]\s*(.*?):\s*$/);
            let text = plain(container.querySelector('[data-testid="selectable-text"]:not([data-testid="quoted-message"] *), .selectable-text:not(.quoted-mention)'));
            if (!text) {
              if (element.querySelector('[data-testid="document-thumb"]')) text = ('[Tệp] ' + textOf(element, '[data-testid="document-thumb-details"] span[title], [data-testid="document-thumb-details"]')).replace(/\s+/g, ' ');
              else if (element.querySelector('[data-testid="audio-play"], [data-icon="audio-play"], [data-icon*="ptt"]')) text = '[Tin nhắn thoại]';
              else if (element.querySelector('[data-testid="video-content"], [data-icon*="video"]')) text = '[Video]';
              else if (element.querySelector('[data-testid="image-thumb"], img[src^="blob:"]')) text = '[Hình ảnh]';
              else if (element.querySelector('[data-testid="sticker"], [data-testid*="sticker"]')) text = '[Nhãn dán]';
              else text = '[Tin nhắn]';
            }
            const author = textOf(element, '[data-testid="author"]');
            list.push({
              id: attr(element, 'data-id') || null, me,
              from: me ? 'Tôi' : (author || (parsed && parsed[3]) || (current && current.name) || ''),
              text, time: parsed ? parsed[1] : (textOf(element, '[data-testid="msg-meta"]') || null), day: parsed ? parsed[2] : null,
            });
          }
          return list;
        },
        input: '#main footer [contenteditable="true"][role="textbox"], #main footer [contenteditable="true"]',
        sendButton() {
          const icon = document.querySelector('#main footer [data-icon="send"], #main footer [data-icon="wds-ic-send-filled"], #main footer [data-testid="send"], #main footer [data-testid="compose-btn-send"]');
          const button = icon && (icon.closest('button, [role="button"]') || icon);
          if (button && visible(button)) return button;
          return [...document.querySelectorAll('#main footer button[aria-label]')].find((b) => /^(gửi|send)$/i.test(attr(b, 'aria-label').trim())) || null;
        },
      },

      messenger: {
        rows() {
          const seen = new Set();
          const rows = [];
          for (const link of document.querySelectorAll('a[href*="/t/"][role="link"]')) {
            const id = (attr(link, 'href').match(/\/t\/([^/?#]+)/) || [])[1];
            if (!id || seen.has(id)) continue;
            seen.add(id);
            const spans = [...link.querySelectorAll('span[dir="auto"]')].filter((span) => !span.querySelector('span[dir="auto"]') && (span.textContent || '').trim());
            const bold = [...link.querySelectorAll('span')].some((span) =>
              [...span.childNodes].some((node) => node.nodeType === 3 && node.textContent.trim()) && parseInt(getComputedStyle(span).fontWeight, 10) >= 600);
            rows.push({
              element: link, target: link, id,
              name: spans[0] ? plain(spans[0]) : '',
              preview: spans.slice(1).map((span) => plain(span)).filter((text) => text && text !== '·').join(' ').replace(/\s*·\s*$/, ''),
              time: textOf(link, 'abbr'), unread: bold ? 1 : 0, muted: false, pinned: false, group: false,
            });
          }
          return rows;
        },
        current() {
          const id = (location.pathname.match(/\/t\/([^/?#]+)/) || [])[1];
          if (!id) return null;
          const row = this.rows().find((r) => r.id === id);
          return { id, name: row ? row.name : document.title.replace(/^\(\d+\)\s*/, '').replace(/\s*\|\s*Facebook$/, '') };
        },
        messages() {
          const list = [];
          const current = this.current();
          const rows = [...document.querySelectorAll('[data-scope="messages_table"][aria-roledescription]')];
          if (!rows.length) return list;
          const area = (rows[0].closest('[role="grid"], [role="main"]') || document.body).getBoundingClientRect();
          const middle = (area.left + area.right) / 2;
          // A run of bubbles from one person starts with a hidden h4: the sender's name, or
          // "Bạn đã gửi"/"You sent" for one's own. Rows after it carry no heading.
          let sender = '';
          let mine = null;
          for (const element of rows) {
            const texts = [...element.querySelectorAll('div[dir="auto"]')].filter((div) => !div.querySelector('div[dir="auto"]'));
            const heading = element.querySelector('h4');
            if (heading) {
              const label = plain(heading);
              mine = /^(bạn đã gửi|you sent)/i.test(label);
              sender = mine ? '' : label;
            }
            let me = mine;
            if (me === null) {
              const box = texts[0] ? texts[0].getBoundingClientRect() : null;
              me = !!box && box.width > 0 && box.left > middle - 10 && (box.left + box.right) / 2 > middle;
            }
            let text = texts.map((div) => plain(div)).filter(Boolean).join('\n');
            if (!text) {
              if (element.querySelector('video')) text = '[Video]';
              else if (element.querySelector('audio, [aria-label*="âm thanh" i], [aria-label*="audio" i]')) text = '[Tin nhắn thoại]';
              else if (element.querySelector('img[src*="scontent"], img[src^="blob:"], img[src*="fbcdn"]')) text = '[Hình ảnh]';
              else text = plain(element, 'h1, h2, h3, h4, h5, h6, [role="heading"], [role="button"]').slice(0, 300) || '[Tin nhắn]';
            }
            list.push({
              id: attr(element, 'data-message-id') || null, me,
              from: me ? 'Tôi' : (sender || (current && current.name) || ''),
              text, time: null, day: null,
            });
          }
          return list;
        },
        input: '[role="main"] [contenteditable="true"][role="textbox"]',
        sendButton() {
          return [...document.querySelectorAll('[role="main"] [role="button"][aria-label]')]
            .find((b) => /^(nhấn enter để gửi|press enter to send|gửi|send)$/i.test(attr(b, 'aria-label').trim()) && visible(b)) || null;
        },
      },
    };

    const adapter = adapters[service];
    if (!adapter) return { error: { code: 'unsupported', message: 'Dịch vụ này chưa hỗ trợ đọc/gửi tin.' } };
    const describe = (row) => ({
      id: row.id, name: row.name, preview: row.preview || '', time: row.time || null,
      unread: row.unread || 0, muted: !!row.muted, pinned: !!row.pinned, group: !!row.group,
    });
    const find = (args) => {
      const rows = adapter.rows();
      if (args.id) {
        // WhatsApp has no ids in its markup, so a row's id is its name and can repeat.
        const byId = rows.filter((row) => String(row.id) === String(args.id));
        if (byId.length > 1) fail('ambiguous', `Có ${byId.length} hội thoại cùng tên "${args.id}" nên ChatDock không biết chọn cái nào.`);
        if (byId.length === 1) return byId[0];
      }
      const wanted = fold(args.name || args.id || '');
      if (!wanted) return null;
      const exact = rows.filter((row) => fold(row.name) === wanted);
      if (exact.length === 1) return exact[0];
      if (exact.length > 1) fail('ambiguous', `Có ${exact.length} hội thoại tên "${args.name || args.id}". Dùng id từ danh sách hội thoại.`);
      const partial = rows.filter((row) => fold(row.name).includes(wanted));
      if (partial.length === 1) return partial[0];
      if (partial.length > 1) fail('ambiguous', `Nhiều hội thoại khớp "${args.name || args.id}": ${partial.slice(0, 6).map((row) => row.name).join(', ')}.`);
      return null;
    };
    const composerText = (input) => plain(input).replace(/\u200b/g, '').trim();
    /// Text compared loosely (case, accents, spacing, blank lines) but keeping line breaks.
    const shape = (s) => String(s || '').split('\n').map(fold).filter(Boolean).join('\n');
    /// The last few messages on screen, to notice when another conversation's messages replace them.
    const recent = () => {
      try {
        const last = adapter.messages().slice(-5);
        return last.length ? JSON.stringify(last.map((m) => [m.id, m.text])) : '';
      } catch (_) { return ''; }
    };
    const field = () => document.querySelector(adapter.input);
    const composer = async () => {
      if (adapter.composer) return adapter.composer();
      const input = field();
      if (input) input.focus();
      return input;
    };
    /// Empties the composer by selecting just its contents; `selectAll` can select the whole page
    /// when the window is in the background.
    const empty = (input) => {
      if (!input) return;
      input.focus();
      const range = document.createRange();
      range.selectNodeContents(input);
      const selection = getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      document.execCommand('delete', false, null);
    };
    const caretToEnd = (input) => {
      if (document.activeElement !== input) input.focus();
      const selection = getSelection();
      if (selection.rangeCount && input.contains(selection.anchorNode) && selection.isCollapsed) {
        const probe = document.createRange();
        probe.selectNodeContents(input);
        probe.setStart(selection.anchorNode, selection.anchorOffset);
        if (!probe.toString()) return;
      }
      const range = document.createRange();
      range.selectNodeContents(input);
      range.collapse(false);
      selection.removeAllRanges();
      selection.addRange(range);
    };

    try {
      switch (op) {
        case 'list': {
          const ready = await waitFor(() => adapter.rows().length > 0, args.wait ? 15000 : 0);
          if (!ready) return { conversations: [], ready: false };
          let rows = adapter.rows().map(describe);
          if (args.unreadOnly) rows = rows.filter((row) => row.unread > 0);
          return { conversations: rows.slice(0, args.limit || 30), ready: true };
        }
        case 'current':
          return { conversation: adapter.current() };
        case 'open': {
          // Telegram's own chat goes by aliases, checked before names so "me" never opens "Mẹ".
          if (service === 'telegram' && /^(saved|self|me)$/i.test(String(args.id || args.name || '').trim())) {
            const self = adapter.selfId();
            if (!self) fail('not_found', 'Không mở được Tin nhắn đã lưu.');
            args = { id: self };
          }
          const current = adapter.current();
          if (current && (String(current.id) === String(args.id) || (!args.id && fold(current.name) === fold(args.name)))) {
            const twins = adapter.rows().filter((row) => String(row.id) === String(current.id)).length;
            if (twins < 2) return { conversation: current, alreadyOpen: true };
          }
          await waitFor(() => adapter.rows().length > 0, 15000);
          const row = find(args);
          const before = recent();
          if (row) {
            press(row.target);
          } else if (service === 'telegram' && args.id && String(args.id) === adapter.selfId()) {
            if (!(await adapter.openSaved())) fail('not_found', 'Không mở được Tin nhắn đã lưu.');
          } else {
            fail('not_found', `Không thấy hội thoại "${args.name || args.id}" trong danh sách đang hiện. Chỉ mở được hội thoại có trong danh sách gần đây.`);
          }
          const wantedId = row ? row.id : args.id;
          const opened = await waitFor(() => {
            const now = adapter.current();
            return now && String(now.id) === String(wantedId) ? now : null;
          }, 10000);
          if (!opened) fail('open_failed', 'Không mở được hội thoại.');
          // The header or URL can change before the new messages replace the old ones.
          if (before) await waitFor(() => recent() !== before, 4000);
          await sleep(600);
          return { conversation: opened };
        }
        case 'read': {
          const current = adapter.current();
          if (!current) fail('no_conversation', 'Chưa mở hội thoại nào.');
          await waitFor(() => adapter.messages().length > 0, 5000);
          const messages = adapter.messages();
          const limit = Math.max(1, Math.min(args.limit || 20, 200));
          return { conversation: current, messages: messages.slice(-limit), total: messages.length };
        }
        case 'compose': {
          const current = adapter.current();
          if (!current) fail('no_conversation', 'Chưa mở hội thoại nào.');
          if (args.expectId && String(current.id) !== String(args.expectId)) fail('conversation_changed', 'Hội thoại đang mở đã đổi.');
          const want = shape(args.text);
          const lines = String(args.text || '').split('\n');
          // Pages re-render the composer right after a conversation opens and when they turn
          // emoji into images, which can drop the caret; so the caret is put back before each
          // line and the whole fill is retried once.
          // Some pages (Zalo) replace the composer element on every edit, so it is looked up again
          // before each step.
          let filled = false;
          for (let attempt = 0; attempt < 2 && !filled; attempt++) {
            if (attempt) await sleep(800);
            if (!(await composer())) fail('no_composer', 'Không tìm thấy ô soạn tin.');
            empty(field());
            for (const [index, line] of lines.entries()) {
              await sleep(60);
              if (index > 0) {
                caretToEnd(field());
                // Zalo's editor and Telegram's ProseMirror ignore `insertLineBreak`; they break lines on Shift+Enter.
                if (adapter.newline === 'shift-enter') {
                  field().dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, shiftKey: true, bubbles: true, cancelable: true }));
                } else document.execCommand('insertLineBreak', false, null);
                await sleep(60);
              }
              if (line) {
                caretToEnd(field());
                document.execCommand('insertText', false, line);
              }
            }
            filled = !!(await waitFor(() => shape(composerText(field())) === want, 2000));
          }
          if (!filled) {
            empty(field());
            fail('compose_failed', 'Không điền được nội dung vào ô soạn tin.');
          }
          await sleep(300);
          return { conversation: current, sendButton: !!adapter.sendButton() };
        }
        case 'submit': {
          const current = adapter.current();
          if (!current) fail('no_conversation', 'Chưa mở hội thoại nào.');
          if (args.expectId && String(current.id) !== String(args.expectId)) fail('conversation_changed', 'Hội thoại đang mở đã đổi.');
          const input = await composer();
          if (!input || !composerText(input)) fail('empty', 'Ô soạn tin đang trống.');
          const before = adapter.messages().length;
          const button = adapter.sendButton();
          if (button) press(button); else key(input, 'Enter', 'Enter', 13);
          const cleared = await waitFor(() => !composerText(field()), 5000);
          if (!cleared) fail('send_failed', 'Đã bấm gửi nhưng nội dung vẫn còn trong ô soạn tin.');
          await waitFor(() => adapter.messages().length > before, 3000);
          return { conversation: current, sent: true, via: button ? 'button' : 'enter' };
        }
        case 'clear': {
          const current = adapter.current();
          if (args.expectId && (!current || String(current.id) !== String(args.expectId))) return { cleared: false, skipped: true };
          if (await composer()) {
            empty(field());
            await sleep(200);
          }
          return { cleared: !field() || !composerText(field()) };
        }
      }
      return { error: { code: 'bad_request', message: 'Thao tác không hợp lệ.' } };
    } catch (error) {
      return { error: { code: error.code || 'page_error', message: String(error.message || error) } };
    }
    """#
}
