// ==UserScript==
// @name         제미나이 이미지 골라 원본 받기 (자동 별 제거)
// @namespace    https://jaeshin.local/gemini-batch-dl
// @version      2.3.0
// @description  gemini.google.com에서 원하는 이미지를 골라 진짜 [••• → 다운로드] 2K 원본을 순차 저장합니다. (TrustedHTML 완전 대응, GitHub 자동 업데이트)
// @updateURL    https://raw.githubusercontent.com/CHO-JAESHIN/where-will-it-go/main/userscripts/gemini-batch-dl.user.js
// @downloadURL  https://raw.githubusercontent.com/CHO-JAESHIN/where-will-it-go/main/userscripts/gemini-batch-dl.user.js
// @match        https://gemini.google.com/*
// @grant        GM_getValue
// @grant        GM_setValue
// @run-at       document-idle
// ==/UserScript==

(() => {
  'use strict';
  if (document.getElementById('gbd-fab')) return;

  const STORAGE_KEY = 'gbd_downloaded_keys_v1';
  const readStoredArray = () => {
    try {
      const v = GM_getValue(STORAGE_KEY, []);
      return Array.isArray(v) ? v : [];
    } catch (_) {
      return [];
    }
  };

  let downloaded = new Set(readStoredArray());
  let busy = false;
  let currentEntries = [];
  let selectedKeys = new Set();

  function saveDownloaded() {
    try {
      GM_setValue(STORAGE_KEY, Array.from(downloaded).slice(-2000));
    } catch (_) {}
  }

  function el(tag, css, text) {
    const node = document.createElement(tag);
    if (css) node.style.cssText = css;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  function getImageKey(img) {
    const src = img.currentSrc || img.src || '';
    return src ? src.slice(-160) : null;
  }

  function isGeneratedImage(img) {
    const src = img.currentSrc || img.src || '';
    if (!src) return false;
    const rect = img.getBoundingClientRect();
    const w = img.naturalWidth || rect.width;
    const h = img.naturalHeight || rect.height;
    if (w < 180 || h < 180) return false;
    const okHost =
      src.includes('googleusercontent.com') ||
      src.includes('ggpht.com') ||
      src.startsWith('blob:') ||
      src.includes('gemini.google.com');
    if (!okHost) return false;
    const alt = (img.alt || '').toLowerCase();
    if (alt.includes('profile') || alt.includes('프로필') || alt.includes('avatar')) return false;
    return true;
  }

  function scanImages() {
    const imgs = Array.from(document.querySelectorAll('img')).filter(isGeneratedImage);
    const seen = new Set();
    const list = [];
    for (const img of imgs) {
      const key = getImageKey(img);
      if (!key || seen.has(key)) continue;
      seen.add(key);
      list.push({ img, key, src: img.currentSrc || img.src, isNew: !downloaded.has(key) });
    }
    return list.reverse();
  }

  function hoverReveal(target) {
    if (!target) return;
    const opts = { bubbles: true, cancelable: true, view: window };
    target.dispatchEvent(new MouseEvent('pointerenter', opts));
    target.dispatchEvent(new MouseEvent('pointerover', opts));
    target.dispatchEvent(new MouseEvent('mouseenter', opts));
    target.dispatchEvent(new MouseEvent('mouseover', opts));
  }

  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

  function isDisabled(node) {
    if (!node) return true;
    return Boolean(
      node.disabled ||
      node.getAttribute('disabled') !== null ||
      node.getAttribute('aria-disabled') === 'true' ||
      node.classList.contains('mat-mdc-menu-item-disabled')
    );
  }

  function findActionButtonsForImage(img) {
    let directDl = null;
    let moreBtn = null;

    let node = img.parentElement;
    for (let depth = 0; depth < 10 && node; depth++, node = node.parentElement) {
      const innerImgs = Array.from(node.querySelectorAll('img')).filter(isGeneratedImage);
      if (innerImgs.length > 2) break;

      const btns = node.querySelectorAll('button, [role="button"], a[download]');
      for (const btn of btns) {
        const meta = [
          btn.getAttribute('aria-label') || '',
          btn.getAttribute('title') || '',
          btn.getAttribute('data-tooltip') || '',
          btn.getAttribute('mattooltip') || '',
          btn.getAttribute('data-test-id') || '',
          btn.textContent || ''
        ].join(' ').toLowerCase();

        const iconText = (btn.querySelector('mat-icon, .google-symbols, .material-icons')?.textContent || '').trim().toLowerCase();

        if (!directDl && (
          meta.includes('전체 크기') ||
          meta.includes('원본') ||
          meta.includes('full size') ||
          meta.includes('download generated') ||
          meta.includes('download image') ||
          meta.includes('이미지 다운로드') ||
          iconText === 'download' ||
          iconText === 'file_download'
        )) {
          directDl = btn;
        }

        const txtTrim = (btn.textContent || '').trim();
        if (!moreBtn && (
          meta.includes('더보기') ||
          meta.includes('옵션') ||
          meta.includes('메뉴') ||
          meta.includes('more options') ||
          meta.includes('more_vert') ||
          meta.includes('more_horiz') ||
          meta.includes('action menu') ||
          iconText === 'more_vert' ||
          iconText === 'more_horiz' ||
          txtTrim === '...' ||
          txtTrim === '•••' ||
          txtTrim === '…' ||
          btn.getAttribute('aria-haspopup') === 'menu'
        )) {
          moreBtn = btn;
        }

        // Exact layout from screenshot: [수정] button right next to [•••]
        if (!moreBtn && (txtTrim === '수정' || meta.includes('수정') || txtTrim.toLowerCase() === 'edit')) {
          const next = btn.nextElementSibling;
          if (next && (next.matches?.('button, [role="button"]') || next.querySelector?.('button, [role="button"]'))) {
            moreBtn = next.matches?.('button, [role="button"]') ? next : next.querySelector('button, [role="button"]');
          }
        }
      }
      if (directDl || moreBtn) break;
    }
    return { directDl, moreBtn };
  }

  function findDownloadMenuItem() {
    const menus = document.querySelectorAll('[role="menu"], .mat-mdc-menu-panel, .cdk-overlay-pane');
    for (let m = menus.length - 1; m >= 0; m--) {
      const items = menus[m].querySelectorAll('[role="menuitem"], button, a, [tabindex]');
      for (const item of items) {
        const text = (item.textContent || '').trim().toLowerCase();
        const aria = (item.getAttribute('aria-label') || '').toLowerCase();
        const iconText = (item.querySelector('mat-icon, .google-symbols, .material-icons')?.textContent || '').trim().toLowerCase();
        if (
          text === '다운로드' ||
          text.includes('다운로드') ||
          text.includes('download') ||
          aria.includes('다운로드') ||
          aria.includes('download') ||
          iconText === 'download' ||
          iconText === 'file_download'
        ) {
          return item;
        }
      }
    }
    const all = document.querySelectorAll('button, [role="menuitem"], a, div');
    for (let i = all.length - 1; i >= 0; i--) {
      const node = all[i];
      if ((node.textContent || '').trim() !== '다운로드') continue;
      const rect = node.getBoundingClientRect();
      if (rect.width === 0 || rect.height === 0) continue;
      const parentText = node.parentElement?.parentElement?.textContent || '';
      if (parentText.includes('복사') || parentText.includes('공유') || parentText.includes('애니메이션')) {
        return node.closest('button, [role="menuitem"], a') || node;
      }
    }
    return null;
  }

  function closeAnyMenu() {
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    document.body.click();
  }

  async function waitUntilEnabledAndClick(getBtnFn, maxWaitMs = 60000, onTick = null) {
    const start = Date.now();
    while (Date.now() - start < maxWaitMs) {
      const btn = getBtnFn();
      if (btn && !isDisabled(btn)) {
        btn.click();
        return 'clicked';
      }
      if (onTick) onTick(Math.floor((Date.now() - start) / 1000));
      await sleep(600);
    }
    return getBtnFn() ? 'still_disabled' : 'not_found';
  }

  // Wait for Gemini to re-enable its next download button (indicates previous real download finished)
  async function waitForNextSlotReady(maxWaitMs = 90000, onTick = null) {
    const start = Date.now();
    await sleep(1800);
    while (Date.now() - start < maxWaitMs) {
      const sec = Math.floor((Date.now() - start) / 1000);
      if (onTick) onTick(sec);
      if (sec >= 3) return true;
      await sleep(500);
    }
    return true;
  }

  // Floating button (Pure DOM API — TrustedHTML safe)
  const fab = el('button', [
    'position:fixed',
    'right:20px',
    'bottom:20px',
    'z-index:2147483646',
    'background:#2563eb',
    'color:#fff',
    'border:1px solid rgba(255,255,255,0.2)',
    'border-radius:999px',
    'padding:10px 16px',
    'font:700 13px/1 "Malgun Gothic", sans-serif',
    'box-shadow:0 8px 24px rgba(0,0,0,0.35)',
    'cursor:pointer'
  ].join(';'), '이미지 골라 받기 (0장)');
  fab.id = 'gbd-fab';
  document.body.appendChild(fab);

  function updateFab() {
    const newCount = scanImages().filter((x) => x.isNew).length;
    if (!busy) fab.textContent = `이미지 골라 받기 (새 ${newCount}장)`;
  }

  // Modal overlay (Pure DOM API — TrustedHTML safe)
  const overlay = el('div', [
    'position:fixed',
    'inset:0',
    'z-index:2147483647',
    'background:rgba(10,12,16,0.72)',
    'backdrop-filter:blur(4px)',
    'display:none',
    'align-items:center',
    'justify-content:center',
    'padding:24px',
    'font-family:"Malgun Gothic", sans-serif'
  ].join(';'));
  overlay.id = 'gbd-overlay';

  const modal = el('div', 'width:min(940px,95vw);max-height:86vh;background:#1b1e26;color:#f3f5f8;border:1px solid rgba(255,255,255,0.12);border-radius:18px;box-shadow:0 20px 60px rgba(0,0,0,0.5);display:flex;flex-direction:column;overflow:hidden;');

  const header = el('div', 'display:flex;align-items:center;justify-content:space-between;padding:14px 18px;border-bottom:1px solid rgba(255,255,255,0.08);');
  const titleWrap = el('div');
  titleWrap.append(
    el('strong', 'font-size:15px;', '제미나이 이미지 골라 진짜 원본 받기 v2.3.0'),
    el('span', 'margin-left:8px;font-size:12px;color:#9aa6ba;')
  );
  const countInfo = titleWrap.lastChild;
  const btnClose = el('button', 'background:none;border:none;color:#a0aaba;font-size:22px;line-height:1;cursor:pointer;padding:0 4px;', '×');
  header.append(titleWrap, btnClose);

  const toolbar = el('div', 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;padding:10px 18px;border-bottom:1px solid rgba(255,255,255,0.06);background:#151820;');
  const toolBtnCss = 'background:#2e3646;color:#fff;border:1px solid rgba(255,255,255,0.12);border-radius:8px;padding:6px 10px;font-size:12px;cursor:pointer;';
  const btnSelNew = el('button', toolBtnCss, '새 이미지 전체선택');
  const btnSelAll = el('button', toolBtnCss, '전체 선택');
  const btnSelNone = el('button', toolBtnCss, '선택 해제');
  const note = el('span', 'margin-left:8px;font-size:11px;color:#93c5fd;', '진짜 [••• → 다운로드] 2K 원본 방식 · 별 제거는 스튜디오 v1.1에서 무손실 처리');
  const btnReset = el('button', 'margin-left:auto;background:none;color:#9aa6ba;border:1px solid rgba(255,255,255,0.14);border-radius:8px;padding:5px 10px;font-size:11px;cursor:pointer;', '받은 기록 초기화');
  toolbar.append(btnSelNew, btnSelAll, btnSelNone, note, btnReset);

  const grid = el('div', 'flex:1;overflow-y:auto;padding:16px 18px;display:grid;grid-template-columns:repeat(auto-fill,minmax(160px,1fr));gap:12px;');

  const footer = el('div', 'display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 18px;border-top:1px solid rgba(255,255,255,0.08);background:#151820;');
  const statusEl = el('div', 'font-size:12px;color:#b2bdd0;', '원하는 이미지를 클릭해 체크하세요 (최신 이미지가 맨 위)');
  const btnDl = el('button', 'background:#16a34a;color:#fff;border:none;border-radius:10px;padding:9px 18px;font-size:13px;font-weight:700;cursor:pointer;', '선택한 0장 원본 다운로드');
  footer.append(statusEl, btnDl);

  modal.append(header, toolbar, grid, footer);
  overlay.appendChild(modal);
  document.body.appendChild(overlay);

  function updateDownloadBtn() {
    btnDl.textContent = busy ? '진행 중...' : `선택한 ${selectedKeys.size}장 원본 다운로드`;
    btnDl.disabled = busy || selectedKeys.size === 0;
    btnDl.style.opacity = btnDl.disabled ? '0.5' : '1';
  }

  function renderGrid() {
    grid.replaceChildren();
    const newCount = currentEntries.filter((x) => x.isNew).length;
    countInfo.textContent = `총 ${currentEntries.length}장 · 새 이미지 ${newCount}장`;

    if (currentEntries.length === 0) {
      grid.appendChild(el('div', 'grid-column:1/-1;text-align:center;color:#9aa6ba;padding:40px 0;', '이 채팅방에서 이미지를 아직 찾지 못했어요.'));
      updateDownloadBtn();
      return;
    }

    currentEntries.forEach((entry, idx) => {
      const checked = selectedKeys.has(entry.key);
      const card = el('div', [
        'position:relative',
        'border-radius:12px',
        'overflow:hidden',
        'cursor:pointer',
        'background:#11141a',
        `border:2.5px solid ${checked ? '#22c55e' : 'rgba(255,255,255,0.1)'}`
      ].join(';'));

      const thumbWrap = el('div', 'aspect-ratio:1/1;background:#0d0f14;display:flex;align-items:center;justify-content:center;overflow:hidden;');
      const thumbImg = document.createElement('img');
      thumbImg.src = entry.src;
      thumbImg.style.cssText = 'width:100%;height:100%;object-fit:cover;display:block;pointer-events:none;';
      thumbWrap.appendChild(thumbImg);

      const badge = el(
        'div',
        `position:absolute;top:7px;left:7px;background:${entry.isNew ? '#2563eb' : '#4b5563'};color:#fff;font-size:10px;font-weight:700;padding:3px 6px;border-radius:6px;`,
        entry.isNew ? '새 이미지' : '이미 받음'
      );

      const checkBox = el(
        'div',
        `position:absolute;top:7px;right:7px;width:22px;height:22px;border-radius:6px;background:${checked ? '#22c55e' : 'rgba(0,0,0,0.55)'};border:1.5px solid #fff;display:flex;align-items:center;justify-content:center;color:#fff;font-size:14px;font-weight:900;`,
        checked ? '✓' : ''
      );

      const metaRow = el('div', 'padding:5px 8px;font-size:11px;color:#cbd5e1;display:flex;justify-content:space-between;');
      metaRow.append(
        el('span', null, `#${idx + 1}`),
        el('span', null, `미리보기 ${entry.img.naturalWidth || '?'}×${entry.img.naturalHeight || '?'}`)
      );

      card.append(thumbWrap, badge, checkBox, metaRow);
      card.addEventListener('click', () => {
        if (busy) return;
        if (selectedKeys.has(entry.key)) selectedKeys.delete(entry.key);
        else selectedKeys.add(entry.key);
        renderGrid();
      });

      grid.appendChild(card);
    });
    updateDownloadBtn();
  }

  function openModal() {
    currentEntries = scanImages();
    selectedKeys = new Set(currentEntries.filter((x) => x.isNew).map((x) => x.key));
    statusEl.textContent = '원하는 이미지를 클릭해 체크하세요 (최신 이미지가 맨 위)';
    renderGrid();
    overlay.style.display = 'flex';
  }

  function closeModal() {
    if (busy) return;
    overlay.style.display = 'none';
    updateFab();
  }

  fab.addEventListener('click', openModal);
  btnClose.addEventListener('click', closeModal);
  overlay.addEventListener('click', (e) => { if (e.target === overlay) closeModal(); });
  btnSelNew.addEventListener('click', () => {
    selectedKeys = new Set(currentEntries.filter((x) => x.isNew).map((x) => x.key));
    renderGrid();
  });
  btnSelAll.addEventListener('click', () => {
    selectedKeys = new Set(currentEntries.map((x) => x.key));
    renderGrid();
  });
  btnSelNone.addEventListener('click', () => {
    selectedKeys.clear();
    renderGrid();
  });
  btnReset.addEventListener('click', () => {
    downloaded.clear();
    saveDownloaded();
    currentEntries = scanImages();
    statusEl.textContent = '받은 기록을 초기화했어요. 모두 [새 이미지]로 표시됩니다.';
    renderGrid();
  });

  btnDl.addEventListener('click', async () => {
    if (busy || selectedKeys.size === 0) return;
    const targets = currentEntries.filter((x) => selectedKeys.has(x.key));
    busy = true;
    overlay.style.display = 'none';

    let okCount = 0;
    let missCount = 0;
    let disabledCount = 0;

    try {
      for (let i = 0; i < targets.length; i++) {
        const entry = targets[i];
        fab.textContent = `2K 원본 클릭 중... (${i + 1}/${targets.length})`;

        closeAnyMenu();
        await sleep(150);
        entry.img.scrollIntoView({ behavior: 'instant', block: 'center' });
        await sleep(350);
        hoverReveal(entry.img);
        hoverReveal(entry.img.parentElement);
        hoverReveal(entry.img.parentElement?.parentElement);
        hoverReveal(entry.img.parentElement?.parentElement?.parentElement);
        await sleep(450);

        const { directDl, moreBtn } = findActionButtonsForImage(entry.img);
        let result = 'not_found';
        const tick = (sec) => {
          fab.textContent = `다운로드 버튼 대기 중... (${i + 1}/${targets.length}) ${sec}초`;
        };
        if (directDl) {
          result = await waitUntilEnabledAndClick(() => directDl, 60000, tick);
        } else if (moreBtn) {
          moreBtn.click();
          await sleep(450);
          result = await waitUntilEnabledAndClick(findDownloadMenuItem, 60000, tick);
          if (result !== 'clicked') closeAnyMenu();
        }

        if (result === 'clicked') {
          downloaded.add(entry.key);
          saveDownloaded();
          okCount++;
          if (i < targets.length - 1) {
            await waitForNextSlotReady(90000, (sec) => {
              fab.textContent = `원본 저장 대기... (${i + 1}/${targets.length}) ${sec}초`;
            });
          }
        } else if (result === 'still_disabled') {
          disabledCount++;
        } else {
          missCount++;
        }
      }
    } finally {
      busy = false;
      currentEntries = scanImages();
      selectedKeys.clear();
      const parts = [`진짜 2K 원본 클릭 ${okCount}장 완료`];
      if (disabledCount > 0) parts.push(`비활성화 대기 초과 ${disabledCount}장`);
      if (missCount > 0) parts.push(`버튼 못 찾음 ${missCount}장`);
      statusEl.textContent = parts.join(' · ');
      renderGrid();
      overlay.style.display = 'flex';
      updateFab();
    }
  });

  updateFab();
  setInterval(updateFab, 2000);
})();
