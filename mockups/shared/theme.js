/* APP_NAME — theme helper for Phase 0 mockups.
 * Sets <html data-theme="light|dark"> from localStorage → system preference.
 * API: Theme.get() → 'light'|'dark'; Theme.set(t); Theme.toggle(); Theme.onChange(fn)
 * Any element with [data-theme-toggle] becomes a toggle button (icon + label auto-updated).
 */
(function () {
  'use strict';
  const KEY = 'appname.theme';
  const mq = window.matchMedia('(prefers-color-scheme: dark)');
  const listeners = new Set();

  function stored() { try { return localStorage.getItem(KEY); } catch (_) { return null; } }
  function system() { return mq.matches ? 'dark' : 'light'; }
  function get() { return document.documentElement.dataset.theme || stored() || system(); }
  function apply(t) {
    document.documentElement.dataset.theme = t;
    document.querySelectorAll('[data-theme-toggle]').forEach(el => {
      el.setAttribute('aria-label', t === 'dark' ? 'Switch to light appearance' : 'Switch to dark appearance');
      el.setAttribute('title', el.getAttribute('aria-label'));
      el.innerHTML = t === 'dark' ? SUN : MOON;
    });
    listeners.forEach(fn => fn(t));
  }
  function set(t, persist = true) {
    if (persist) { try { localStorage.setItem(KEY, t); } catch (_) {} }
    apply(t);
  }
  function toggle() { set(get() === 'dark' ? 'light' : 'dark'); }
  function onChange(fn) { listeners.add(fn); return () => listeners.delete(fn); }

  const SUN = '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>';
  const MOON = '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/></svg>';

  // Initial paint before first frame to avoid flash.
  apply(stored() || system());
  mq.addEventListener('change', () => { if (!stored()) apply(system()); });
  document.addEventListener('DOMContentLoaded', () => {
    apply(get());
    document.querySelectorAll('[data-theme-toggle]').forEach(el => el.addEventListener('click', toggle));
  });

  window.Theme = { get, set, toggle, onChange };
})();
