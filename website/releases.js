(async () => {
  const repo = "realcoderandom/SnapClip";
  const releases = `https://github.com/${repo}/releases`;
  let release;
  try {
    const response = await fetch(`https://api.github.com/repos/${repo}/releases/latest`, {
      signal: AbortSignal.timeout(5000),
      credentials: "omit",
      referrerPolicy: "no-referrer",
    });
    if (!response.ok) return;
    release = await response.json();
  } catch {
    // The static links still open GitHub Releases when the API is unavailable.
    return;
  }

  const tag = release?.tag_name;
  if (typeof tag !== "string" || !/^v\d+(?:\.\d+){0,2}$/.test(tag)) return;
  if (release.draft || release.prerelease || !Array.isArray(release.assets)) return;

  // A release can become visible while the second DMG is still uploading.
  const downloads = new Map();
  for (const arch of ["arm64", "x86_64"]) {
    const name = `SnapClip-${tag.slice(1)}-${arch}.dmg`;
    const url = `${releases}/download/${tag}/${name}`;
    const uploaded = release.assets.some(asset =>
      asset?.name === name && asset.state === "uploaded" && asset.browser_download_url === url
    );
    if (!uploaded) return;
    downloads.set(arch, url);
  }

  for (const [arch, url] of downloads) {
    document.querySelectorAll(`a[data-dmg="${arch}"]`).forEach(link => { link.href = url; });
  }
  document.querySelectorAll("[data-release]").forEach(label => { label.textContent = tag; });
  document.querySelectorAll("a[data-release-link]").forEach(link => {
    link.href = `${releases}/tag/${tag}`;
  });
})();
