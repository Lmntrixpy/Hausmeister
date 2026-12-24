/// JavaScript injected at document start into the Home Assistant frontend page that hosts one
/// custom card. It reuses the official runtime instead of imitating it:
///
/// - the frontend boots normally (external auth supplies the token) and keeps its own
///   WebSocket connection, so the card gets the real `hass` object with states, services,
///   translations, themes and `callService`;
/// - the frontend UI (`<home-assistant>`) stays in the DOM but hidden;
/// - Lovelace resources (`lovelace/resources`) are loaded like `loadLovelaceResources`;
/// - the card is created with the frontend's own `loadCardHelpers().createCardElement`;
/// - every new `hass` object is passed on to the card;
/// - card events go to Swift: size, grid options, `hass-more-info`, `hass-action`,
///   `navigate()` (`location-changed`).
enum CustomCardRuntimeScript {
    static let source = #"""
    (() => {
      if (window.__hausmeister) { return; }
      const post = (message) => {
        try { window.webkit.messageHandlers.hausmeister.postMessage(message); } catch (e) {}
      };
      const hostPath = location.pathname + location.search;

      const style = document.createElement("style");
      style.textContent = `
        html, body { background: transparent !important; margin: 0; padding: 0; overflow: hidden; }
        home-assistant, #ha-launch-screen { display: none !important; }
        #hausmeister-root { display: block; width: 100%; box-sizing: border-box; }
        #hausmeister-root.fill { height: 100vh; }
        #hausmeister-root.fill > * { display: block; height: 100%; }
      `;
      document.documentElement.appendChild(style);

      // navigate() inside a card pushes history and fires location-changed on window.
      // Registered at document start, this listener runs before the frontend's router.
      window.addEventListener("location-changed", (event) => {
        const path = location.pathname + location.search + location.hash;
        if (path === hostPath) { return; }
        event.stopImmediatePropagation();
        history.replaceState(history.state, "", hostPath);
        post({ type: "navigate", path });
      }, true);

      window.addEventListener("error", (event) => post({ type: "log", message: String(event.message) }));
      window.addEventListener("unhandledrejection", (event) => post({ type: "log", message: String(event.reason) }));

      let payload = null;
      let hass = null;
      let element = null;
      let elementType = null;
      let root = null;
      let resources = null;
      let building = false;
      let buildAgain = false;

      const ensureRoot = () => {
        if (root) { return root; }
        root = document.createElement("div");
        root.id = "hausmeister-root";
        document.body.appendChild(root);
        root.addEventListener("hass-more-info", (event) => {
          event.stopPropagation();
          const entityId = event.detail && event.detail.entityId;
          if (entityId) { post({ type: "more-info", entity_id: entityId }); }
        });
        root.addEventListener("hass-action", (event) => {
          event.stopPropagation();
          const detail = event.detail || {};
          post({ type: "action", config: detail.config || {}, action: detail.action || "tap" });
        });
        root.addEventListener("ll-rebuild", (event) => {
          event.stopPropagation();
          element = null;
          build();
        });
        new ResizeObserver(() => reportSize()).observe(root);
        return root;
      };

      const reportSize = () => {
        if (!root) { return; }
        const target = root.firstElementChild;
        const height = target ? Math.ceil(target.getBoundingClientRect().height) : 0;
        post({ type: "size", height });
      };

      const reportGridOptions = () => {
        if (!element) { return; }
        try {
          const grid = typeof element.getGridOptions === "function" ? element.getGridOptions() : undefined;
          const legacy = grid ? undefined : (typeof element.getLayoutOptions === "function" ? element.getLayoutOptions() : undefined);
          post({ type: "grid-options", grid_options: grid, layout_options: legacy });
        } catch (e) {
          post({ type: "grid-options" });
        }
      };

      const loadResources = () => {
        if (resources) { return resources; }
        resources = hass.callWS({ type: "lovelace/resources" }).catch(() => []).then((list) => Promise.all(
          list.map((resource) => new Promise((resolve) => {
            const url = new URL(resource.url, location.origin).toString();
            let node;
            if (resource.type === "css") {
              node = document.createElement("link");
              node.rel = "stylesheet";
              node.href = url;
              document.head.appendChild(node);
            } else {
              node = document.createElement("script");
              node.async = true;
              if (resource.type === "module") { node.type = "module"; }
              node.src = url;
              document.body.appendChild(node);
            }
            node.onload = resolve;
            node.onerror = () => { post({ type: "log", message: "Resource failed: " + url }); resolve(); };
          }))
        ));
        return resources;
      };

      const build = async () => {
        if (!payload || !hass) { return; }
        if (building) { buildAgain = true; return; }
        building = true;
        try {
          await loadResources();
          const config = payload.config;
          const host = ensureRoot();
          host.classList.toggle("fill", !!payload.fill);
          if (element && elementType === config.type && typeof element.setConfig === "function") {
            element.setConfig(config);
          } else {
            const helpers = await window.loadCardHelpers();
            element = helpers.createCardElement(config);
            elementType = config.type;
            host.replaceChildren(element);
          }
          if (payload.layout) { element.layout = payload.layout; }
          element.hass = hass;
          if (element.updateComplete) { await element.updateComplete; }
          post({ type: "rendered" });
          reportGridOptions();
          reportSize();
          // Some cards size themselves after their first render.
          setTimeout(() => { reportGridOptions(); reportSize(); }, 300);
        } catch (e) {
          post({ type: "error", message: String(e && e.message || e) });
        } finally {
          building = false;
          if (buildAgain) { buildAgain = false; build(); }
        }
      };

      const setHass = (next) => {
        if (!next || next === hass || !next.states) { return; }
        const first = !hass;
        hass = next;
        if (element) { element.hass = hass; }
        if (first) { build(); }
      };

      // <home-assistant> replaces its hass object on every change; follow it through the
      // reactive property setter, with polling as a fallback.
      const attach = () => {
        const app = document.querySelector("home-assistant");
        if (!app) { return false; }
        let proto = Object.getPrototypeOf(app);
        let descriptor;
        while (proto && !(descriptor = Object.getOwnPropertyDescriptor(proto, "hass"))) {
          proto = Object.getPrototypeOf(proto);
        }
        if (descriptor && descriptor.get && descriptor.set) {
          Object.defineProperty(app, "hass", {
            configurable: true,
            get() { return descriptor.get.call(this); },
            set(value) { descriptor.set.call(this, value); setHass(value); },
          });
        }
        setInterval(() => setHass(app.hass), 250);
        setHass(app.hass);
        return true;
      };
      const waitForApp = () => { if (!attach()) { setTimeout(waitForApp, 50); } };
      if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", waitForApp);
      } else {
        waitForApp();
      }

      window.__hausmeister = {
        render(next) {
          payload = next;
          if (hass) { build(); }
        },
      };
    })();
    """#
}
