import Foundation

enum Scripts {
    /// Appended to WebKit's default user agent so sites treat the view as desktop Safari.
    static let applicationNameForUserAgent: String = {
        let version = Bundle(path: "/Applications/Safari.app")?
            .infoDictionary?["CFBundleShortVersionString"] as? String ?? "18.6"
        return "Version/\(version) Safari/605.1.15"
    }()

    /// Runs in the page's own JS world at document start. WKWebView has no Web Notifications,
    /// so this provides `Notification` / `showNotification` and forwards them to the app. It also
    /// lets the app report the account as hidden while another account is on screen, so sites keep
    /// sending notifications and do not mark background conversations as read.
    static let pageShim = #"""
    (() => {
      'use strict';
      if (window.__chatdock) return;
      const handlers = window.webkit && window.webkit.messageHandlers;
      const post = (message) => {
        try { handlers && handlers.chatdock && handlers.chatdock.postMessage(message); } catch (_) {}
      };
      const state = { active: false, seq: 0, live: new Map() };

      const plain = (value, depth = 0) => {
        if (value == null || depth > 4) return '';
        if (typeof value === 'string') return value;
        if (typeof value === 'number' || typeof value === 'boolean') return String(value);
        try {
          const props = value.props || {};
          if (Array.isArray(props.content) && props.content.length) return plain(props.content[0], depth + 1);
          if (props.children != null) {
            const kids = Array.isArray(props.children) ? props.children : [props.children];
            return kids.map((kid) => plain(kid, depth + 1)).join('');
          }
        } catch (_) {}
        return '';
      };
      // blob: avatars (Telegram) only exist inside the page, so they are sent as data: URLs.
      const iconData = (url) => new Promise((resolve) => {
        if (!url.startsWith('blob:')) return resolve(url);
        const timer = setTimeout(() => resolve(''), 800);
        const done = (value) => { clearTimeout(timer); resolve(value); };
        fetch(url).then((r) => r.blob()).then((blob) => {
          if (blob.size > 1500000 || !/^image\//.test(blob.type)) return done('');
          const reader = new FileReader();
          reader.onload = () => done(String(reader.result || ''));
          reader.onerror = () => done('');
          reader.readAsDataURL(blob);
        }).catch(() => done(''));
      });
      const absolute = (value) => {
        try { return value ? new URL(String(value), location.href).href : ''; } catch (_) { return ''; }
      };

      try {
        const proto = Document.prototype;
        const hidden = Object.getOwnPropertyDescriptor(proto, 'hidden');
        const visibility = Object.getOwnPropertyDescriptor(proto, 'visibilityState');
        const hasFocus = proto.hasFocus;
        if (hidden && hidden.get) {
          Object.defineProperty(proto, 'hidden', {
            configurable: true, enumerable: true,
            get() { return !state.active || hidden.get.call(this); }
          });
        }
        if (visibility && visibility.get) {
          Object.defineProperty(proto, 'visibilityState', {
            configurable: true, enumerable: true,
            get() { return state.active ? visibility.get.call(this) : 'hidden'; }
          });
        }
        if (typeof hasFocus === 'function') {
          proto.hasFocus = function () { return state.active && hasFocus.call(this); };
        }
      } catch (_) {}

      // Counts the page's open WebSockets so the app can tell when its live connection has
      // died and never come back (it then reloads the page). A subclass keeps instanceof,
      // the static constants and every method of the native class.
      try {
        const NativeSocket = window.WebSocket;
        if (typeof NativeSocket === 'function') {
          let open = 0;
          const report = () => post({ type: 'realtime', open });
          class ChatDockSocket extends NativeSocket {
            constructor(...args) {
              super(...args);
              let counted = false;
              this.addEventListener('open', () => { if (!counted) { counted = true; open += 1; report(); } });
              this.addEventListener('close', () => { if (counted) { counted = false; open = Math.max(0, open - 1); report(); } });
            }
          }
          Object.defineProperty(ChatDockSocket, 'name', { value: 'WebSocket' });
          Object.defineProperty(window, 'WebSocket', { value: ChatDockSocket, configurable: true, writable: true, enumerable: false });
        }
      } catch (_) {}

      // Uncaught errors of the page, for Settings › Hiệu năng: only the error text and the script's
      // address without its query, each kind once, at most ten per page.
      try {
        let reported = 0;
        const seen = new Set();
        const where = (file) => {
          try { const url = new URL(String(file), location.href); return url.host + url.pathname; } catch (_) { return ''; }
        };
        const report = (message, file, line) => {
          const text = String(message == null ? '' : message).slice(0, 300);
          const source = file ? where(file) : '';
          const key = text + '|' + source + '|' + line;
          if (reported >= 10 || seen.has(key)) return;
          seen.add(key);
          reported += 1;
          post({ type: 'scriptError', message: text, source, line: Number(line) || 0 });
        };
        window.addEventListener('error', (event) => {
          if (event instanceof ErrorEvent) report(event.message, event.filename, event.lineno);
        });
        window.addEventListener('unhandledrejection', (event) => {
          const reason = event && event.reason;
          const text = reason && typeof reason === 'object' && 'message' in reason ? reason.message : reason;
          report('Unhandled rejection: ' + text, reason && reason.sourceURL, reason && reason.line);
        });
      } catch (_) {}

      class ChatDockNotification extends EventTarget {
        constructor(title, options) {
          super();
          const opts = options || {};
          const id = 'n' + (++state.seq) + '-' + Date.now().toString(36);
          Object.defineProperty(this, '__id', { value: id });
          this.title = plain(title);
          this.body = plain(opts.body);
          this.tag = opts.tag != null ? String(opts.tag) : '';
          this.icon = absolute(opts.icon);
          this.image = absolute(opts.image);
          this.badge = absolute(opts.badge);
          this.data = opts.data === undefined ? null : opts.data;
          this.silent = !!opts.silent;
          this.renotify = !!opts.renotify;
          this.requireInteraction = !!opts.requireInteraction;
          this.dir = opts.dir || 'auto';
          this.lang = opts.lang || '';
          this.timestamp = opts.timestamp || Date.now();
          this.actions = [];
          this.onclick = null;
          this.onclose = null;
          this.onerror = null;
          this.onshow = null;
          state.live.set(id, this);
          if (state.live.size > 300) state.live.delete(state.live.keys().next().value);
          const fields = Object.keys(opts).filter((key) => opts[key] != null && opts[key] !== '').sort().join(',');
          const message = { type: 'notify', id, title: this.title, body: this.body, tag: this.tag, silent: this.silent, fields,
                            bodyType: typeof opts.body };
          iconData(this.icon).then((icon) => post(Object.assign(message, { icon })));
          setTimeout(() => this.__fire('show'), 0);
        }
        __fire(type) {
          const event = new Event(type, { cancelable: true });
          const handler = this['on' + type];
          if (typeof handler === 'function') {
            try { handler.call(this, event); } catch (error) { console.error(error); }
          }
          this.dispatchEvent(event);
          return event;
        }
        close() {
          if (!state.live.delete(this.__id)) return;
          post({ type: 'close', id: this.__id });
          this.__fire('close');
        }
        static get permission() { return 'granted'; }
        static get maxActions() { return 0; }
        static requestPermission(callback) {
          if (typeof callback === 'function') {
            try { callback('granted'); } catch (_) {}
          }
          return Promise.resolve('granted');
        }
      }

      try {
        Object.defineProperty(window, 'Notification', {
          configurable: true, writable: true, value: ChatDockNotification
        });
      } catch (_) {}

      try {
        if (window.ServiceWorkerRegistration) {
          const proto = window.ServiceWorkerRegistration.prototype;
          proto.showNotification = function (title, options) {
            new ChatDockNotification(title, options);
            return Promise.resolve();
          };
          proto.getNotifications = function () {
            return Promise.resolve([...state.live.values()]);
          };
        }
      } catch (_) {}

      try {
        const permissions = navigator.permissions;
        if (permissions && typeof permissions.query === 'function') {
          const query = permissions.query.bind(permissions);
          permissions.query = (descriptor) => {
            const name = descriptor && descriptor.name;
            if (name === 'notifications' || name === 'push') {
              const status = new EventTarget();
              status.state = 'granted';
              status.status = 'granted';
              status.name = name;
              status.onchange = null;
              return Promise.resolve(status);
            }
            return query(descriptor);
          };
        }
      } catch (_) {}

      const setActive = (value) => {
        const next = !!value;
        if (next === state.active) return;
        state.active = next;
        try { document.dispatchEvent(new Event('visibilitychange')); } catch (_) {}
      };

      const click = (id) => {
        try { window.focus(); } catch (_) {}
        const notification = state.live.get(String(id));
        if (!notification) return false;
        notification.__fire('click');
        return true;
      };

      Object.defineProperty(window, '__chatdock', {
        value: Object.freeze({ setActive, click, version: 1 }),
        configurable: false, enumerable: false, writable: false
      });
      post({ type: 'hello' });
    })();
    """#

    /// Per-service cosmetic fixes (e.g. Zalo's "download Zalo PC" banners). Runs in the isolated
    /// world; the DOM is shared so styles still apply. Returns nil when there is nothing to do.
    static func cleanup(css: String, hideByText rules: [TextHideRule], autoClick clicks: [TextClickRule] = []) -> String? {
        guard !css.isEmpty || !rules.isEmpty || !clicks.isEmpty else { return nil }
        let payload: [String: Any] = [
            "css": css,
            "rules": rules.map { ["selector": $0.selector, "pattern": $0.pattern] },
            "clicks": clicks.map { ["selector": $0.selector, "pattern": $0.pattern] },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8)
        else { return nil }
        return cleanupTemplate.replacingOccurrences(of: "__CHATDOCK_CLEANUP__", with: json)
    }

    /// Document-start JS that drops leftover localStorage keys. Skipped in popups (window.opener),
    /// which share the account's storage with the live main page and must not touch its keys.
    static func clearStaleStorage(_ keys: [String]) -> String? {
        guard !keys.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: keys),
              let json = String(data: data, encoding: .utf8)
        else { return nil }
        return """
        (() => {
          if (window.opener) return;
          try { for (const key of \(json)) localStorage.removeItem(key); } catch (_) {}
        })()
        """
    }

    /// JS that clicks the first visible element matching an auto-click rule.
    /// Run by the app (isolated world) after the page reports a match; returns Bool.
    static func autoClickJS(_ rules: [TextClickRule]) -> String? {
        guard !rules.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: rules.map { ["selector": $0.selector, "pattern": $0.pattern] }),
              let json = String(data: data, encoding: .utf8)
        else { return nil }
        return """
        (() => {
          const rules = \(json).map((rule) => ({ selector: rule.selector, pattern: new RegExp(rule.pattern, 'i') }));
          for (const rule of rules) {
            for (const element of document.querySelectorAll(rule.selector)) {
              if (!rule.pattern.test((element.textContent || '').trim())) continue;
              const box = element.getBoundingClientRect();
              if (box.width === 0 || box.height === 0) continue;
              element.click();
              return true;
            }
          }
          return false;
        })()
        """
    }

    private static let cleanupTemplate = #"""
    (() => {
      'use strict';
      if (window.__chatdockCleanup) return;
      window.__chatdockCleanup = true;
      const config = __CHATDOCK_CLEANUP__;
      const handlers = window.webkit && window.webkit.messageHandlers;
      const post = (message) => {
        try { handlers && handlers.chatdockProbe && handlers.chatdockProbe.postMessage(message); } catch (_) {}
      };
      if (config.css) {
        const style = document.createElement('style');
        style.dataset.chatdock = 'cleanup';
        style.textContent = config.css;
        (document.head || document.documentElement).appendChild(style);
      }
      const rules = config.rules.map((rule) => ({ selector: rule.selector, pattern: new RegExp(rule.pattern, 'i') }));
      const clickRules = (config.clicks || []).map((rule) => ({ selector: rule.selector, pattern: new RegExp(rule.pattern, 'i') }));
      if (!rules.length && !clickRules.length) return;
      // Detection only: the page reports a matching button and the app performs the click
      // (WebSession). A page-local cooldown cannot survive the reload Zalo does after
      // "Kích hoạt", and storage in this isolated world does not persist either, so the
      // real cooldown lives in the app. The 2s post throttle just keeps the sweep quiet.
      let lastAutoPost = 0;
      let queued = false;
      const sweep = () => {
        queued = false;
        for (const rule of clickRules) {
          for (const element of document.querySelectorAll(rule.selector)) {
            const text = (element.textContent || '').trim();
            if (!rule.pattern.test(text)) continue;
            const box = element.getBoundingClientRect();
            if (box.width === 0 || box.height === 0) continue;
            if (Date.now() - lastAutoPost > 2000) {
              lastAutoPost = Date.now();
              post({ type: 'autoclick', text: text.slice(0, 40) });
            }
            break;
          }
        }
        for (const rule of rules) {
          document.querySelectorAll(rule.selector).forEach((element) => {
            const hide = rule.pattern.test(element.textContent || '');
            if (hide && element.style.display !== 'none') {
              element.dataset.chatdockHidden = '1';
              element.style.setProperty('display', 'none', 'important');
            } else if (!hide && element.dataset.chatdockHidden) {
              delete element.dataset.chatdockHidden;
              element.style.removeProperty('display');
            }
          });
        }
      };
      const start = () => {
        new MutationObserver(() => {
          // Not requestAnimationFrame: it never fires while the account is off screen.
          if (!queued) { queued = true; setTimeout(sweep, 60); }
        }).observe(document.documentElement, { childList: true, subtree: true, characterData: true });
        sweep();
      };
      if (document.documentElement) start(); else document.addEventListener('DOMContentLoaded', start);
    })();
    """#

    /// Runs in an isolated content world (the page cannot see or tamper with it) and reports
    /// the unread count. Selector strategies adapted from ferdium-recipes (MIT).
    static func probe(_ probe: UnreadProbe) -> String {
        probeTemplate.replacingOccurrences(of: "__CHATDOCK_SERVICE__", with: probe.rawValue)
    }

    private static let probeTemplate = #"""
    (() => {
      'use strict';
      if (window.__chatdockProbe) return;
      window.__chatdockProbe = true;
      const SERVICE = '__CHATDOCK_SERVICE__';
      const handlers = window.webkit && window.webkit.messageHandlers;
      const post = (message) => {
        try { handlers && handlers.chatdockProbe && handlers.chatdockProbe.postMessage(message); } catch (_) {}
      };
      const toInt = (value) => {
        const match = String(value == null ? '' : value).replace(/[.,\s]/g, '').match(/\d+/);
        return match ? parseInt(match[0], 10) : 0;
      };
      const fromTitle = () => {
        const match = document.title.match(/\((\d+)\+?\)/) || document.title.match(/^\[(\d+)\]/);
        return match ? parseInt(match[1], 10) : 0;
      };
      const iconDigits = (element) => {
        const cls = element ? element.getAttribute('class') || '' : '';
        return cls.match(/fa-(\d)(_?plus)?/i);
      };

      let waDb = null;
      let waOpening = false;
      let waCache = null;
      let waCacheAt = 0;
      let waCacheTitle = null;
      let waCacheRows = -1;

      const counters = {
        zalo() {
          const tab = document.querySelector('[data-translate-title="STR_TAB_MESSAGE"]');
          const badge = tab && tab.querySelector('[class*="leftbar-unread-badge"]');
          if (!badge) return fromTitle();
          const content = badge.querySelector('.z-noti-badge__content') || badge;
          const label = (content.textContent || '').trim();
          if (/\d/.test(label)) return toInt(label);
          const total = iconDigits(content);
          if (total && !total[2]) return parseInt(total[1], 10);
          let sum = 0;
          document.querySelectorAll('.conv-action__unread-v2 > div:not([class*="--noti-disable"])').forEach((row) => {
            const item = row.querySelector('.z-noti-badge__content');
            const text = item ? (item.textContent || '').trim() : '';
            const digits = iconDigits(item);
            sum += /\d/.test(text) ? toInt(text) : digits ? (digits[2] ? 6 : parseInt(digits[1], 10)) : 1;
          });
          return Math.max(sum, total ? 6 : 1);
        },

        // facebook.com's title count mixes in bell notifications and friend requests, so count
        // unread rows in the conversation list instead and use the title only before it renders.
        messenger() {
          const links = document.querySelectorAll('a[href*="/t/"][role="link"]');
          if (!links.length) return location.hostname.endsWith('messenger.com') ? fromTitle() : 0;
          const unreadLabel = /unread|chưa đọc|mark as read|đánh dấu là đã đọc/i;
          // Facebook dropped the unread aria-labels; an unread row now only shows its name and
          // preview in bold (600+), read rows stay at 400-500.
          const hasBoldText = (link) => {
            for (const span of link.querySelectorAll('span')) {
              const ownText = [...span.childNodes].some((node) => node.nodeType === 3 && node.textContent.trim());
              if (ownText && parseInt(getComputedStyle(span).fontWeight, 10) >= 600) return true;
            }
            return false;
          };
          const seen = new Set();
          for (const link of links) {
            const href = link.getAttribute('href') || '';
            const thread = (href.match(/\/t\/([^/?#]+)/) || [])[1];
            if (!thread || seen.has(thread)) continue;
            const row = link.closest('[role="row"], [role="listitem"], [data-testid="mwthreadlist-item"]') || link;
            const labels = [link.getAttribute('aria-label') || ''];
            row.querySelectorAll('[aria-label]').forEach((el) => labels.push(el.getAttribute('aria-label') || ''));
            if (labels.some((label) => unreadLabel.test(label)) || hasBoldText(link)) seen.add(thread);
          }
          return seen.size;
        },

        telegram() {
          let sum = 0;
          document.querySelectorAll('.chat-list .ListItem .ChatBadge.unread:not(.muted)').forEach((badge) => {
            sum += toInt(badge.textContent);
          });
          document.querySelectorAll('.rp:not(.is-muted)').forEach((row) => {
            const badge = row.querySelector('.dialog-subtitle-badge');
            if (badge) sum += toInt(badge.textContent);
          });
          return Math.max(sum, fromTitle());
        },

        whatsapp() {
          // Reading the whole chat store is not free; only re-read when the title changes
          // (WhatsApp updates it on new messages), the number of chats changes (the store is
          // still filling in right after load) or every 15 seconds.
          const fresh = waCache != null && document.title === waCacheTitle && Date.now() - waCacheAt < 15000;
          return new Promise((resolve) => {
            const fallback = () => resolve(fromTitle());
            if (!waDb) {
              if (!waOpening && indexedDB && typeof indexedDB.databases === 'function') {
                waOpening = true;
                indexedDB.databases().then((list) => {
                  if (!list.some((db) => db.name === 'model-storage')) { waOpening = false; return; }
                  const request = indexedDB.open('model-storage');
                  request.onsuccess = () => {
                    waDb = request.result;
                    waDb.onversionchange = () => { try { waDb.close(); } catch (_) {} waDb = null; };
                    waOpening = false;
                  };
                  request.onerror = () => { waOpening = false; };
                  request.onblocked = () => { waOpening = false; };
                }).catch(() => { waOpening = false; });
              }
              return fallback();
            }
            try {
              const store = waDb.transaction('chat', 'readonly').objectStore('chat');
              if (fresh) {
                const rows = store.count();
                rows.onsuccess = () => {
                  if (rows.result === waCacheRows) { resolve(waCache); return; }
                  readAll(store, resolve, fallback);
                };
                rows.onerror = fallback;
                return;
              }
              readAll(store, resolve, fallback);
            } catch (_) {
              waDb = null;
              fallback();
            }
          });

          function readAll(store, resolve, fallback) {
            const query = store.getAll();
            query.onsuccess = () => {
              let sum = 0;
              const nowSeconds = Date.now() / 1000;
              for (const chat of query.result || []) {
                // muteExpiration is a Unix time in seconds, -1 for "always"; an expired mute is 0 or in the past.
                const expiry = Number(chat.muteExpiration) || 0;
                const muted = expiry === -1 || expiry > nowSeconds || !!chat.isAutoMuted;
                if (chat.unreadCount > 0 && !chat.archive && !muted) sum += chat.unreadCount;
              }
              waCache = sum;
              waCacheAt = Date.now();
              waCacheTitle = document.title;
              waCacheRows = (query.result || []).length;
              resolve(sum);
            };
            query.onerror = fallback;
          }
        },

        // Number badges in the server list are mentions and direct messages. Discord puts "•" in
        // the title when servers only have messages that do not mention you: shown as a dot.
        discord() {
          let direct = 0;
          document.querySelectorAll('[class*="lowerBadge_"] [class*="numberBadge_"]').forEach((badge) => {
            direct += toInt(badge.textContent);
          });
          const count = Math.max(direct, fromTitle());
          return { count, indirect: count === 0 && /^\s*•|•\s*Discord/.test(document.title) };
        },

        title: fromTitle
      };

      let lastCount = -1;
      let lastIndirect = false;
      const tick = async () => {
        let count = 0;
        let indirect = false;
        try {
          const result = await (counters[SERVICE] || counters.title)();
          if (result && typeof result === 'object') {
            count = result.count;
            indirect = !!result.indirect;
          } else {
            count = result;
          }
        } catch (_) { count = fromTitle(); }
        if (!Number.isFinite(count) || count < 0) count = 0;
        if (count !== lastCount || indirect !== lastIndirect) {
          lastCount = count;
          lastIndirect = indirect;
          post({ type: 'unread', count, indirect });
        }
      };
      setInterval(tick, 2000);
      tick();
    })();
    """#
}
