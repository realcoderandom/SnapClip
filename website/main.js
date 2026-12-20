"use strict";

const one = selector => document.querySelector(selector);
const all = selector => Array.from(document.querySelectorAll(selector));

// On small screens, keep navigation in the normal keyboard order when expanded.
const menu = one("#menu");
const nav = one("#navigation");
function setMenu(open) {
  nav.classList.toggle("open", open);
  menu.setAttribute("aria-expanded", String(open));
  menu.querySelector("use").setAttribute("href", open ? "./assets/icons.svg#close" : "./assets/icons.svg#menu");
}

menu.addEventListener("click", () => {
  const opening = !nav.classList.contains("open");
  setMenu(opening);
  if (opening) nav.querySelector("a").focus({ preventScroll: true });
});
document.addEventListener("click", event => {
  if (nav.classList.contains("open") && !menu.contains(event.target)) setMenu(false);
});
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && nav.classList.contains("open")) {
    setMenu(false);
    menu.focus();
  }
});
window.matchMedia("(max-width: 760px)").addEventListener("change", () => setMenu(false));

const tabs = all('[role="tab"]');
const captions = all(".captions p");
function selectTab(index) {
  tabs.forEach((tab, i) => {
    const active = index === i;
    tab.setAttribute("aria-selected", String(active));
    tab.tabIndex = active ? 0 : -1;
    document.getElementById(tab.getAttribute("aria-controls")).hidden = !active;
    captions[i].hidden = !active;
  });
}

tabs.forEach((tab, i) => {
  tab.addEventListener("click", () => selectTab(i));
  tab.addEventListener("keydown", event => {
    const targets = {
      ArrowRight: (i + 1) % tabs.length,
      ArrowLeft: (i + tabs.length - 1) % tabs.length,
      Home: 0,
      End: tabs.length - 1,
    };
    if (!Object.hasOwn(targets, event.key)) return;
    event.preventDefault();
    selectTab(targets[event.key]);
    tabs[targets[event.key]].focus();
  });
});

// Only filter the example rows in the page. No system clipboard access.
const search = one(".mini-app input");
const rows = all(".mini-row");
const filters = all(".filters button");
function filterClips() {
  const query = search.value.trim().toLowerCase();
  const kind = one('.filters [aria-pressed="true"]').dataset.kind;
  let matches = 0;
  for (const row of rows) {
    const label = row.querySelector("span").textContent.toLowerCase();
    row.hidden = (kind !== "all" && row.dataset.kind !== kind) || !label.includes(query);
    if (!row.hidden) matches++;
  }
  one(".empty").hidden = matches > 0;
  one("#count").textContent = matches + " / " + rows.length;
}
search.addEventListener("input", filterClips);
for (const filter of filters) {
  filter.addEventListener("click", () => {
    for (const button of filters) button.setAttribute("aria-pressed", String(button === filter));
    filterClips();
  });
}

// Load only the active language, and avoid playing offscreen demonstrations.
const motion = window.matchMedia("(prefers-reduced-motion: reduce)");
const clips = all(".movie video");
const visible = new Set();
const pausedByUser = new Set();
const isEnglish = () => document.documentElement.lang === "en";
const clipSource = name => "./assets/" + name + "." + document.documentElement.lang + ".mp4";
const viewer = one("#viewer");
const viewerContent = one(".viewer-content");

function updateButton(video) {
  const button = video.nextElementSibling;
  const label = video.paused ? ["播放演示", "Play demo"] : ["暂停演示", "Pause demo"];
  button.setAttribute("aria-label", label[Number(isEnglish())]);
  button.querySelector("use").setAttribute("href", video.paused ? "./assets/icons.svg#play" : "./assets/icons.svg#pause");
}

function syncClip(video) {
  if (!visible.has(video) || document.hidden || viewer.open) {
    video.pause();
    return;
  }
  const source = clipSource(video.dataset.clip);
  if (video.getAttribute("src") !== source) {
    video.poster = source.replace(".mp4", ".jpg");
    video.preload = motion.matches ? "none" : "auto";
    video.src = source;
  }
  if (!motion.matches && !pausedByUser.has(video)) {
    video.play().catch(() => updateButton(video));
  }
}

const observer = new IntersectionObserver(entries => {
  for (const entry of entries) {
    if (entry.isIntersecting) visible.add(entry.target);
    else visible.delete(entry.target);
    syncClip(entry.target);
  }
});
for (const video of clips) {
  observer.observe(video);
  video.addEventListener("play", () => updateButton(video));
  video.addEventListener("pause", () => updateButton(video));
  video.nextElementSibling.addEventListener("click", () => {
    if (video.paused) {
      pausedByUser.delete(video);
      video.play().catch(() => updateButton(video));
    } else {
      pausedByUser.add(video);
      video.pause();
    }
  });
}
document.addEventListener("visibilitychange", () => clips.forEach(syncClip));
motion.addEventListener("change", () => {
  for (const video of clips) {
    if (motion.matches) video.pause();
    else syncClip(video);
  }
});

// Show the entire guide first. Zoom around the point the visitor chose.
const zoom = one(".zoom");
function setZoom(active, x = .5, y = .5) {
  viewerContent.classList.toggle("zoomed", active);
  zoom.setAttribute("aria-pressed", String(active));
  zoom.querySelector("use").setAttribute("href", active ? "./assets/icons.svg#zoom-out" : "./assets/icons.svg#zoom");
  viewerContent.scrollLeft = viewerContent.scrollWidth * x - viewerContent.clientWidth / 2;
  viewerContent.scrollTop = viewerContent.scrollHeight * y - viewerContent.clientHeight / 2;
}
zoom.addEventListener("click", () => setZoom(!viewerContent.classList.contains("zoomed")));
viewerContent.addEventListener("click", event => {
  if (event.target.tagName !== "IMG") return;
  const rect = event.target.getBoundingClientRect();
  setZoom(!viewerContent.classList.contains("zoomed"), event.offsetX / rect.width, event.offsetY / rect.height);
});
function openViewer(title, media) {
  one("#viewer-title").textContent = title;
  viewerContent.replaceChildren(media);
  zoom.hidden = media.tagName !== "IMG";
  setZoom(false);
  viewer.showModal();
  clips.forEach(syncClip);
}
one(".close-viewer").addEventListener("click", () => viewer.close());
viewer.addEventListener("click", event => {
  if (event.target === viewer) viewer.close();
});
viewer.addEventListener("close", () => {
  viewerContent.querySelector("video")?.pause();
  viewerContent.replaceChildren();
  clips.forEach(syncClip);
});
for (const button of all(".enlarge")) {
  button.addEventListener("click", () => {
    const scene = button.querySelector("img");
    const image = new Image();
    image.src = scene.currentSrc || scene.src;
    image.alt = scene.alt;
    image.classList.toggle("portrait", scene.naturalHeight > scene.naturalWidth);
    const tab = document.getElementById(button.parentElement.getAttribute("aria-labelledby"));
    openViewer(tab.textContent, image);
  });
}
function viewDemo(name, title, time = 0) {
  const video = document.createElement("video");
  video.src = clipSource(name);
  video.controls = true;
  video.muted = true;
  video.playsInline = true;
  video.loop = !motion.matches;
  video.currentTime = time;
  video.setAttribute("aria-label", title);
  openViewer(title, video);
  video.play().catch(() => { /* Native controls remain available. */ });
}
for (const video of clips) {
  const open = () => viewDemo(video.dataset.clip, video.getAttribute("aria-label"), video.currentTime);
  video.addEventListener("click", open);
  video.parentElement.querySelector(".expand").addEventListener("click", open);
}
one(".reader-demo").addEventListener("click", () => {
  viewDemo("reader", isEnglish()
    ? "Dev preview · Select and copy part of a SQL query"
    : "开发版演示 · 从 SQL 全文中复制筛选条件");
});

// Retain the original nodes so Chinese headings keep their deliberate line breaks.
const translations = all("[data-en]").map(el => [el, Array.from(el.childNodes)]);
const aria = all("[data-aria-en]").map(el => [el, el.getAttribute("aria-label")]);
const scenes = all("img[data-alt-en]").map(img => {
  const portrait = img.parentElement.querySelector("source");
  return { img, src: img.getAttribute("src"), alt: img.alt, portrait, media: portrait.media };
});
const docs = all("[data-doc]").map(el => [el, el.href]);
const langButton = one("#language span");
const initialTitle = document.title;
const description = one('meta[name="description"]');
const initialDescription = description.content;

function setLanguage(en) {
  document.documentElement.lang = en ? "en" : "zh-CN";
  document.title = en ? "SnapClip · Clipboard & screenshots for Mac" : initialTitle;
  description.content = en
    ? "A free, open-source Mac menu bar app for clipboard history, screenshots, GIF recording, on-device text recognition and pinned notes."
    : initialDescription;
  langButton.lang = en ? "zh-CN" : "en";
  langButton.textContent = en ? "中文" : "English";
  for (const [el, original] of translations) {
    if (en) el.textContent = el.dataset.en;
    else el.replaceChildren(...original);
  }
  for (const [el, original] of aria) el.setAttribute("aria-label", en ? el.dataset.ariaEn : original);
  for (const { img, src, alt, portrait, media } of scenes) {
    portrait.media = en ? "not all" : media;
    const target = en ? src.replace(".zh-CN.webp", ".en.webp") : src;
    if (img.getAttribute("src") !== target) img.src = target;
    img.alt = en ? img.dataset.altEn : alt;
  }
  for (const [el, original] of docs) {
    const hash = el.dataset.doc === "privacy" ? "privacy-and-permissions" : el.dataset.doc;
    el.href = en ? "https://github.com/realcoderandom/SnapClip#" + hash : original;
  }
  search.placeholder = en ? "Search “Qingyu”" : "试试搜索「青屿」";
  filterClips();
  for (const video of clips) {
    syncClip(video);
    updateButton(video);
  }
}

setLanguage(new URL(location.href).searchParams.get("lang") === "en");
one("#language").addEventListener("click", () => {
  const en = !isEnglish();
  const url = new URL(location.href);
  if (en) url.searchParams.set("lang", "en");
  else url.searchParams.delete("lang");
  history.replaceState(null, "", url);
  setLanguage(en);
});
