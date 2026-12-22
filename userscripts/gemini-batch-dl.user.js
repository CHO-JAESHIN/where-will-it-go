// ==UserScript==
// @name         제미나이 이미지 골라 원본 받기 (자동 별 제거)
// @namespace    https://jaeshin.local/gemini-batch-dl
// @version      2.2.2
// @description  gemini.google.com에서 원하는 이미지를 골라 원본을 받고, 별 워터마크를 정확한 알파 역블렌딩(96x96/48x48 자동 선택)으로 제거한 PNG를 저장합니다. (TrustedHTML 완전 대응)
// @updateURL    https://raw.githubusercontent.com/CHO-JAESHIN/where-will-it-go/main/userscripts/gemini-batch-dl.user.js
// @downloadURL  https://raw.githubusercontent.com/CHO-JAESHIN/where-will-it-go/main/userscripts/gemini-batch-dl.user.js
// @match        https://gemini.google.com/*
// @grant        GM_getValue
// @grant        GM_setValue
// @grant        GM_xmlhttpRequest
// @connect      googleusercontent.com
// @connect      *.googleusercontent.com
// @connect      ggpht.com
// @connect      *.ggpht.com
// @connect      gemini.google.com
// @run-at       document-idle
// ==/UserScript==

(() => {
  'use strict';
  if (document.getElementById('gbd-fab')) return;

  // Exact 96x96 Gemini sparkle alpha map (extracted from pure black 2K Gemini PNG, alpha center = 128/255 ≈ 0.502)
  const ALPHA96_B64 = 'iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAAAAADH8yjkAAAFYElEQVRoBbXBrWMiiQGH4feNWVR3XNcdrkhccYuMa2QkMjJy/4OejIxERkamjjokkjrOrZxzc4Zfh29IgAzZ3eeRhgy1Xr8ajznCcJw0ZaC4B37/KxyQGI4xSGOGzi3wPGGfwbBgeEsucdMFJs/sEQKGE+QS9wVQ/X41NyxJDIaT5ALtAQvDPwg1Q81IqBn2GENNLnDTZWH8YpCwZgDDljGsyQXuCxb++jdLxlAzLBkWjDGsyVkSNvzHLSvDPwhLOjcsCAQwxoCEBWnutsPKbMiWYcOwZViRN4xhybCnuGfj4c9wggHDljRhgJsuG6MROwaDwbAiOAcDyDkSFowp7tmqHioQ5xjAgOFqzpK5SqgZkHMkBozxa5+d0X8DGBaMoWZYk7BgkLeMMRwqBgU71UMlYcsYNgyGJZG3jBCWhIDhpsu+0QgDhgVjqBlek1cMGA6Z4p4D1WPJkgHDhuGQNHPT5dD0iUbkNcOGYa1zy2vDGQvGsGM4JOcYVu4LXisfKxqQHYNhw7DV7/PW+D8BY5BwiuwYDFsGMJIvdxwznGEw7DEcki0h7BgEcpXPg4JjyseKBQPGgDEcki2JAYyRAIKBf3U5bvrEggEkhrcEDGAwSC0CwRgNX/uc8jLGUDOAxIBA2JANCQYkgJEgpD3gtOFMYgxLQqgZNmRBIEiMwVCTYPx81+K06rGkZoQYjNE5hjUNBwyGNfk8KDinHJYYruaGmhADhjVZE2KQgGGtGBScVw5LY8AAEozBsCJIAIkBAxJWWncF7/k+rDhwlbAjCxJWDBJqhuL2C+8rh3+GDcMhDXuMhAVDMShoohyWgOEYAcOSwSCRSIpBQTPlsMSwxxiWZMOwYsDQvm3RVPU04xiD7Bi2/Oc1lxiNeM1Q07Bh2GjddLjMZFRiWDBsqeGt9k3Bpcqn7xiWDGtKzQAGQ81P/R4fMRqxJgFDTVYMV3MM0L4p+Jjy5X8xgGHJIEIk1Ix8vu7wcZPRnwFjDEuyZeRTr9fih0xGJfsEcU5NPvV6LX5UOZmU7HgVCAaKbq/FTzEZlWyIBOS3fpufZzqZsiJg2p1ui5+rnE1m1PRTp91p8SuUs+n30t41v9KL9wW/UuW3Fr9Sae+aX+lFii+ddsGvUE1n00oW2t12wc9VTaYzarLW6Xb4eWajGTWDLBko+l1+imo8KdmQPUW3W/CjqvG4MmzIgaLf5YdU43HFPsFQM2C4+lu/y8dNX0oOaahJ0LkQOtcFH1M+z3hNBIJEgkT42ucjxqOKNwRDzWCQGPn7bcGlyucZR4gBjEQIEqDod7nM9LkyhtekJqFmEMJSv88lXsYcJ68IkeBvty2aqp5mnCAgEMBczTGs+HlQ0Ew5LAFjDK8IQliQGHaKQUET5bDkJAHDccWg4H3fn0pOk5oxYDAcaA2+8J7yseIMAYMxLBj2FYOC88phyTlSk3BCMSg4pxyWnCWHDIeKuxanVY+l4RzZMGB4oz3gtOEMwzliWDMc07vmlNEIDOfIhs457rbDcZNn3iUYaldzTmndFRxTDkveJTtCOKY94JjH77xPVgyGU657vDUa0YCA4R2tu4LXygeaEAMYYzipPeC1pylNyILhHbcdDk2eaUQDhvcUdy0OPJQ0IhtCOK3fZ9/kmWZkx4DhuNZ9i51yWHLAcJwckHBCv8/OaERDcshwQuu+xdZDSUNSMzTQ77MxeaYpaay4Z+OhpCkx1AwYzhq0WZk+8ZrhOKkZmmgPWHma0piGxr61WCgfaE5DY9c9FibPNCcXaA9YGM5oTi7xrQWUD1xALnHTBSbPXEAu0b0BnqZcQC7R+gY8lFxALtLrtUZjLvF/I6lb2qNExAsAAAAASUVORK5CYII=';

  const STORAGE_KEY = 'gbd_downloaded_keys_v1';
  const CLEAN_KEY = 'gbd_auto_clean_v2';
  const readStoredArray = () => {
    try {
      const v = GM_getValue(STORAGE_KEY, []);
      return Array.isArray(v) ? v : [];
    } catch (_) {
      return [];
    }
  };
  const readStoredBool = (def) => {
    try {
      const v = GM_getValue(CLEAN_KEY, def);
      return typeof v === 'boolean' ? v : def;
    } catch (_) {
      return def;
    }
  };

  let downloaded = new Set(readStoredArray());
  let autoClean = readStoredBool(true);
  let busy = false;
  let currentEntries = [];
  let selectedKeys = new Set();
  let cachedAlpha96 = null;
  let cachedAlpha48 = null;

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

  function base64ToUint8(b64) {
    const bin = atob(b64);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  async function getAlphaMap(size) {
    if (size === 96 && cachedAlpha96) return cachedAlpha96;
    if (size === 48 && cachedAlpha48) return cachedAlpha48;

    const bytes = base64ToUint8(ALPHA96_B64);
    const blob = new Blob([bytes], { type: 'image/png' });
    const bmp = await createImageBitmap(blob);
    const canvas = document.createElement('canvas');
    canvas.width = size;
    canvas.height = size;
    const ctx = canvas.getContext('2d');
    ctx.drawImage(bmp, 0, 0, size, size);
    const data = ctx.getImageData(0, 0, size, size).data;
    const arr = new Float32Array(size * size);
    for (let i = 0; i < size * size; i++) arr[i] = data[i * 4] / 255.0;
    if (size === 96) cachedAlpha96 = arr;
    else cachedAlpha48 = arr;
    return arr;
  }

  function gmFetchBlob(url) {
    return new Promise((resolve, reject) => {
      GM_xmlhttpRequest({
        method: 'GET',
        url,
        responseType: 'blob',
        withCredentials: true,
        onload: (res) => {
          if (res.status >= 200 && res.status < 300 && res.response) {
            resolve(res.response);
          } else {
            GM_xmlhttpRequest({
              method: 'GET',
              url,
              responseType: 'blob',
              withCredentials: false,
              onload: (res2) => {
                if (res2.status >= 200 && res2.status < 300 && res2.response) resolve(res2.response);
                else reject(new Error(`HTTP ${res2.status}`));
              },
              onerror: () => reject(new Error('네트워크 오류'))
            });
          }
        },
        onerror: () => reject(new Error('네트워크 오류'))
      });
    });
  }

  function upgradeToFullSizeUrl(rawUrl) {
    if (!rawUrl) return rawUrl;
    if (rawUrl.includes('googleusercontent.com') || rawUrl.includes('ggpht.com')) {
      const idx = rawUrl.lastIndexOf('=');
      if (idx > rawUrl.lastIndexOf('/')) {
        const suffix = rawUrl.slice(idx + 1);
        if (/^[swhrcpdv]\d+/i.test(suffix) || suffix.includes('-rj') || suffix.includes('-rw')) {
          return rawUrl.slice(0, idx) + '=s0';
        }
      }
      return rawUrl + '=s0';
    }
    return rawUrl;
  }

  async function scoreSparkleCandidate(ctx, w, h, size, margin) {
    const x0 = w - margin - size;
    const y0 = h - margin - size;
    if (x0 < 0 || y0 < 0) return null;

    const alpha = await getAlphaMap(size);
    const imgData = ctx.getImageData(x0, y0, size, size);
    const d = imgData.data;
    const n = size * size;

    let sumIn = 0, cntIn = 0, sumOut = 0, cntOut = 0, sumL = 0, sumA = 0;
    for (let i = 0; i < n; i++) {
      const p = i * 4;
      const lum = 0.299 * d[p] + 0.587 * d[p + 1] + 0.114 * d[p + 2];
      sumL += lum; sumA += alpha[i];
      if (alpha[i] > 0.15) { sumIn += lum; cntIn++; }
      else if (alpha[i] < 0.01) { sumOut += lum; cntOut++; }
    }
    const meanIn = cntIn ? sumIn / cntIn : 255;
    const meanOut = cntOut ? sumOut / cntOut : 255;
    if (meanIn > 250 && meanOut > 250) {
      return { size, margin, x0, y0, whiteBg: true, corr: 0, cLum: meanIn, d, imgData, alpha };
    }

    const muL = sumL / n;
    const muA = sumA / n;
    let num = 0, denL = 0, denA = 0;
    for (let i = 0; i < n; i++) {
      const p = i * 4;
      const dl = (0.299 * d[p] + 0.587 * d[p + 1] + 0.114 * d[p + 2]) - muL;
      const da = alpha[i] - muA;
      num += dl * da; denL += dl * dl; denA += da * da;
    }
    const corr = (denL > 1e-3 && denA > 1e-6) ? num / Math.sqrt(denL * denA) : 0;
    const cIdx = (Math.floor(size / 2) * size + Math.floor(size / 2)) * 4;
    const cLum = 0.299 * d[cIdx] + 0.587 * d[cIdx + 1] + 0.114 * d[cIdx + 2];
    return { size, margin, x0, y0, whiteBg: false, corr, cLum, meanIn, meanOut, d, imgData, alpha };
  }

  async function removeSparkleInverseAlpha(ctx, w, h) {
    // Test BOTH 96x96 (margin 64) and 48x48 (margin 32) so wide/tall images never pick the wrong size
    const c96 = await scoreSparkleCandidate(ctx, w, h, 96, 64);
    const c48 = await scoreSparkleCandidate(ctx, w, h, 48, 32);
    const cands = [c96, c48].filter(Boolean);
    if (!cands.length) return { removed: false, reason: 'too_small' };

    const nonWhite = cands.filter((c) => !c.whiteBg);
    if (!nonWhite.length) return { removed: false, reason: 'white_bg' };

    nonWhite.sort((a, b) => b.corr - a.corr);
    const best = nonWhite[0];
    const detail = `${best.size}px corr=${best.corr.toFixed(2)} c=${Math.round(best.cLum)}`;
    if (best.corr < 0.08 && !(best.cLum >= 115 && best.cLum <= 145)) {
      return { removed: false, reason: detail };
    }

    const { d, alpha, size, x0, y0, imgData } = best;
    const n = size * size;
    for (let i = 0; i < n; i++) {
      const a = alpha[i];
      if (a < 0.005) continue;
      const p = i * 4;
      const inv = 1.0 / Math.max(1.0 - a, 0.05);
      d[p] = Math.max(0, Math.min(255, Math.round((d[p] - a * 255.0) * inv)));
      d[p + 1] = Math.max(0, Math.min(255, Math.round((d[p + 1] - a * 255.0) * inv)));
      d[p + 2] = Math.max(0, Math.min(255, Math.round((d[p + 2] - a * 255.0) * inv)));
    }
    ctx.putImageData(imgData, x0, y0);
    return { removed: true, corr: Number(best.corr.toFixed(3)), size, reason: detail };
  }

  function triggerBrowserSave(blob, filename) {
    const objUrl = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = objUrl;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(objUrl), 5000);
  }

  async function downloadAndCleanByUrl(srcUrl, index) {
    const fullUrl = upgradeToFullSizeUrl(srcUrl);
    const blob = await gmFetchBlob(fullUrl);
    const bmp = await createImageBitmap(blob);
    const canvas = document.createElement('canvas');
    canvas.width = bmp.width;
    canvas.height = bmp.height;
    const ctx = canvas.getContext('2d');
    ctx.drawImage(bmp, 0, 0);

    let wmRemoved = false;
    let reason = '';
    if (autoClean) {
      const res = await removeSparkleInverseAlpha(ctx, bmp.width, bmp.height);
      wmRemoved = res.removed;
      reason = res.reason || '';
    }

    const outBlob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));
    if (!outBlob) throw new Error('PNG 변환 실패');
    const ts = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
    const suffix = wmRemoved ? '_clean' : '';
    triggerBrowserSave(outBlob, `gemini_${ts}_${index}${suffix}.png`);
    return { width: bmp.width, height: bmp.height, wmRemoved, reason };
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

  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

  // Build Floating Button (Pure DOM API — zero innerHTML for TrustedHTML compliance)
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

  // Build Modal Overlay (Pure DOM API — zero innerHTML)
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

  // Header
  const header = el('div', 'display:flex;align-items:center;justify-content:space-between;padding:14px 18px;border-bottom:1px solid rgba(255,255,255,0.08);');
  const titleWrap = el('div');
  const titleEl = el('strong', 'font-size:15px;', '제미나이 이미지 골라 원본 받기 v2.2.2');
  const countInfo = el('span', 'margin-left:8px;font-size:12px;color:#9aa6ba;');
  titleWrap.append(titleEl, countInfo);
  const btnClose = el('button', 'background:none;border:none;color:#a0aaba;font-size:22px;line-height:1;cursor:pointer;padding:0 4px;', '×');
  header.append(titleWrap, btnClose);

  // Toolbar
  const toolbar = el('div', 'display:flex;align-items:center;flex-wrap:wrap;gap:8px;padding:10px 18px;border-bottom:1px solid rgba(255,255,255,0.06);background:#151820;');
  const toolBtnCss = 'background:#2e3646;color:#fff;border:1px solid rgba(255,255,255,0.12);border-radius:8px;padding:6px 10px;font-size:12px;cursor:pointer;';
  const btnSelNew = el('button', toolBtnCss, '새 이미지 전체선택');
  const btnSelAll = el('button', toolBtnCss, '전체 선택');
  const btnSelNone = el('button', toolBtnCss, '선택 해제');

  const cleanLabel = el('label', 'display:flex;align-items:center;gap:6px;margin-left:10px;font-size:12px;color:#d8f5e0;cursor:pointer;background:#1f3328;border:1px solid rgba(34,197,94,0.35);padding:5px 10px;border-radius:8px;');
  const cleanChk = document.createElement('input');
  cleanChk.type = 'checkbox';
  cleanChk.checked = autoClean;
  cleanChk.style.cssText = 'accent-color:#22c55e;cursor:pointer;';
  cleanLabel.append(cleanChk, el('span', null, '우하단 별 마크 자동 제거'));

  const btnReset = el('button', 'margin-left:auto;background:none;color:#9aa6ba;border:1px solid rgba(255,255,255,0.14);border-radius:8px;padding:5px 10px;font-size:11px;cursor:pointer;', '받은 기록 초기화');
  toolbar.append(btnSelNew, btnSelAll, btnSelNone, cleanLabel, btnReset);

  // Grid
  const grid = el('div', 'flex:1;overflow-y:auto;padding:16px 18px;display:grid;grid-template-columns:repeat(auto-fill,minmax(160px,1fr));gap:12px;');

  // Footer
  const footer = el('div', 'display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 18px;border-top:1px solid rgba(255,255,255,0.08);background:#151820;');
  const statusEl = el('div', 'font-size:12px;color:#b2bdd0;', '원하는 이미지를 클릭해 체크하세요 (최신 이미지가 맨 위)');
  const btnDl = el('button', 'background:#16a34a;color:#fff;border:none;border-radius:10px;padding:9px 18px;font-size:13px;font-weight:700;cursor:pointer;', '선택한 0장 다운로드');
  footer.append(statusEl, btnDl);

  modal.append(header, toolbar, grid, footer);
  overlay.appendChild(modal);
  document.body.appendChild(overlay);

  cleanChk.addEventListener('change', () => {
    autoClean = cleanChk.checked;
    try { GM_setValue(CLEAN_KEY, autoClean); } catch (_) {}
  });

  function updateDownloadBtn() {
    btnDl.textContent = busy ? '진행 중...' : `선택한 ${selectedKeys.size}장 다운로드`;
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
    updateDownloadBtn();

    let okCount = 0;
    let wmCount = 0;
    let lastSize = '';
    let lastReason = '';
    const errs = [];

    try {
      for (let i = 0; i < targets.length; i++) {
        const entry = targets[i];
        statusEl.textContent = `원본 받고 별 마크 지우는 중... (${i + 1}/${targets.length})`;
        fab.textContent = `처리 중... (${i + 1}/${targets.length})`;
        try {
          const res = await downloadAndCleanByUrl(entry.src, i + 1);
          okCount++;
          if (res.wmRemoved) wmCount++;
          lastSize = `${res.width}×${res.height}`;
          if (res.reason) lastReason = res.reason;
          downloaded.add(entry.key);
          saveDownloaded();
        } catch (e) {
          errs.push(String(e?.message || e));
        }
        await sleep(300);
      }
    } finally {
      busy = false;
      currentEntries = scanImages();
      selectedKeys.clear();
      const parts = [`저장 ${okCount}장${lastSize ? ` (최근 ${lastSize})` : ''}`];
      if (autoClean) {
        parts.push(`별 제거 ${wmCount}장`);
        if (wmCount === 0 && lastReason) parts.push(`진단: ${lastReason}`);
      }
      if (errs.length > 0) parts.push(`실패 ${errs.length}장(${errs[0]})`);
      statusEl.textContent = parts.join(' · ');
      renderGrid();
      updateFab();
    }
  });

  updateFab();
  setInterval(updateFab, 2000);
})();
