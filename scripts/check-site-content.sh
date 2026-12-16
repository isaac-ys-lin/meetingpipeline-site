#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
MODE="${1:-full}"
CSS_VERSION="20260928-trace-app-type"

if [[ "$MODE" != "full" && "$MODE" != "pages-only" ]]; then
  echo "usage: scripts/check-site-content.sh [full|pages-only]" >&2
  exit 2
fi

require_file() {
  local file="$1"
  test -f "$file" || {
    echo "Missing required file: $file" >&2
    exit 1
  }
}

require_match() {
  local file="$1"
  local pattern="$2"
  rg -F -n -- "$pattern" "$file" >/dev/null || {
    echo "Missing required content in $file: $pattern" >&2
    exit 1
  }
}

require_count() {
  local file="$1"
  local pattern="$2"
  local expected="$3"
  local actual
  actual="$( (rg -F -o -- "$pattern" "$file" || true) | wc -l | tr -d ' ')"
  [[ "$actual" == "$expected" ]] || {
    echo "Unexpected content count in $file: $pattern (expected $expected, got $actual)" >&2
    exit 1
  }
}

require_regex() {
  local file="$1"
  local pattern="$2"
  rg -U -n -- "$pattern" "$file" >/dev/null || {
    echo "Missing required pattern in $file: $pattern" >&2
    exit 1
  }
}

require_no_regex() {
  local file="$1"
  local pattern="$2"
  if rg -U -n -- "$pattern" "$file" >/dev/null; then
    echo "Forbidden content in $file: $pattern" >&2
    exit 1
  fi
}

require_jq() {
  local file="$1"
  local expr="$2"
  local label="$3"
  jq -e "$expr" "$file" >/dev/null || {
    echo "Failed JSON check ($label) in $file" >&2
    exit 1
  }
}

require_absent() {
  local file="$1"
  test ! -e "$file" || {
    echo "Forbidden legacy file still exists: $file" >&2
    exit 1
  }
}

require_png() {
  local file="$1"
  local signature
  signature="$(od -An -t x1 -N 8 "$file" | tr -d '[:space:]')"
  [[ "$signature" == "89504e470d0a1a0a" ]] || {
    echo "Invalid PNG signature in $file" >&2
    exit 1
  }
}

require_sha256() {
  local file="$1"
  local expected="$2"
  local actual
  actual="$(shasum -a 256 "$file" | awk '{print $1}')"
  [[ "$actual" == "$expected" ]] || {
    echo "Unexpected SHA-256 in $file: $actual" >&2
    exit 1
  }
}

find_tidy_html5() {
  local tidy_path
  tidy_path="$(command -v tidy || true)"
  [[ -n "$tidy_path" ]] || return 1

  if command -v brew >/dev/null 2>&1 && brew list --formula tidy-html5 >/dev/null 2>&1; then
    local tidy_realpath tidy_prefix tidy_cellar
    tidy_realpath="$(realpath "$tidy_path")"
    tidy_prefix="$(brew --prefix tidy-html5)"
    tidy_cellar="$(brew --cellar tidy-html5)"
    [[ "$tidy_realpath" == "$tidy_prefix"/* || "$tidy_realpath" == "$tidy_cellar"/* ]] || return 1
  else
    "$tidy_path" -version 2>&1 | rg -F -q -- "HTML5" || return 1
  fi

  printf '%s\n' "$tidy_path"
}

required_files=(
  "index.html"
  "gemini-api-key/index.html"
  "models/index.html"
  "speaker-analysis/index.html"
  "privacy/index.html"
  "support/index.html"
  "en/index.html"
  "en/gemini-api-key/index.html"
  "en/models/index.html"
  "en/speaker-analysis/index.html"
  "en/privacy/index.html"
  "en/support/index.html"
)

for file in "${required_files[@]}"; do
  require_file "$file"
done

require_file "styles.css"
require_file "home-1.5.css"
require_file "app-icon.png"
require_file "brand-icon.png"
# Pages load small icons derived from the synced 1024px masters with sips.
# GitHub Pages serves large files slowly, so a 42px logo must not pull 450KB.
require_png_size() {
  local file="$1" expected="$2"
  local w h
  w="$(sips -g pixelWidth "$file" | awk '/pixelWidth/{print $2}')"
  h="$(sips -g pixelHeight "$file" | awk '/pixelHeight/{print $2}')"
  [[ "${w}x${h}" == "$expected" ]] || { echo "Unexpected size for $file: ${w}x${h}" >&2; exit 1; }
}
if command -v sips >/dev/null 2>&1; then
  require_png_size "brand-icon-126.png" "126x126"
  require_png_size "favicon-64.png" "64x64"
  require_png_size "apple-touch-icon-180.png" "180x180"
fi
for file in "${required_files[@]}"; do
  require_no_regex "$file" 'src="[./]*brand-icon\.png"|href="[./]*app-icon\.png"'
  require_match "$file" 'rel="apple-touch-icon"'
done
require_file "model-catalog.json"
require_jq "model-catalog.json" '
  .schemaVersion == 2
  and .updatedAt == "2026-09-03"
  and (.models | length) == 4
  and (.models | all(.settingsHint | type == "string" and length > 0))
  and (.models | all(.settingsHintEn | type == "string" and length > 0))
  and (.models | any(.id == "gemini-flash" and .kind == "transcription" and .modelID == "gemini-3.5-flash-lite" and .recommended == true and .capabilities.transcriptionTransport == "generateContent"))
  and (.models | any(.id == "gemini-transcribe" and .kind == "transcription" and .modelID == "gemini-3.5-transcribe" and .recommended == false and .capabilities.transcriptionTransport == "nativeTranscribe"))
  and (.models | any(.id == "gemini-flash-analysis" and .kind == "analysis" and .modelID == "gemini-3.5-flash-lite" and .recommended == false and .thinkingLevel == null))
  and (.models | any(.id == "gemini-pro-analysis" and .kind == "analysis" and .modelID == "gemini-3.8-flash" and .recommended == true and .thinkingLevel == "low" and .fallbackModelIDs == ["gemini-3.5-flash-lite"]))
  and (.models | map(select(.kind == "transcription" and .modelID == "gemini-3.8-flash")) | length == 0)
  and (.models | map(select(.thinkingLevel == "low")) | length == 1)
' "frozen v1 catalog (4 entries)"

require_file "model-catalog-v2.json"
require_jq "model-catalog-v2.json" '
  .schemaVersion == 2
  and .updatedAt == "2026-12-06"
  and (.models | length) == 5
  and (.models | all(.pricing == null))
  and (.models | all(.status == "stable"))
  and (.models | all(.settingsHint | type == "string" and length > 0))
  and (.models | all(.settingsHintEn | type == "string" and length > 0))
  and (.models[0] | .id == "gemini-transcribe" and .kind == "transcription" and .label == "Gemini 3.5 Transcribe" and .modelID == "gemini-3.5-transcribe" and .recommended == true and .capabilities.transcriptionTransport == "nativeTranscribe" and .thinkingLevel == null)
  and (.models[1] | .id == "gemini-flash" and .kind == "transcription" and .label == "Gemini 3.5 Flash-Lite" and .modelID == "gemini-3.5-flash-lite" and .recommended == false and .capabilities.transcriptionTransport == "generateContent" and .thinkingLevel == null)
  and (.models[2] | .id == "gemini-flash-analysis" and .kind == "analysis" and .label == "Gemini 3.5 Flash-Lite" and .modelID == "gemini-3.5-flash-lite" and .fallbackModelIDs == [] and .recommended == false and .thinkingLevel == null)
  and (.models[3] | .id == "gemini-pro-analysis" and .kind == "analysis" and .label == "Gemini 4 Hydrogen" and .modelID == "gemini-4-hydrogen" and .fallbackModelIDs == ["gemini-3.5-flash-lite"] and .recommended == true and .thinkingLevel == "low")
  and (.models[4] | .id == "gemini-deep-analysis" and .kind == "analysis" and .label == "Gemini 4 Neon" and .modelID == "gemini-4-neon" and .fallbackModelIDs == ["gemini-4-hydrogen", "gemini-3.5-flash-lite"] and .recommended == false and .thinkingLevel == "medium")
' "v2 catalog (5 entries)"

# The public cost explainer must track the v2 catalog and its dated pricing
# assumptions. Keep both languages numerically identical so a copy-only update
# cannot silently leave one set of estimates stale.
for file in "models/index.html" "en/models/index.html"; do
  require_match "$file" 'gemini-3.5-flash-lite'
  require_match "$file" 'gemini-3.5-transcribe'
  require_match "$file" 'gemini-4-hydrogen'
  require_match "$file" 'gemini-4-neon'
  require_match "$file" 'USD 0.30 / 1M'
  require_match "$file" 'USD 0.03 / 1M'
  require_match "$file" 'USD 2.50 / 1M'
  require_match "$file" 'USD 1.50 / 1M'
  require_match "$file" 'USD 0.075 / 1M'
  require_match "$file" 'USD 7.50 / 1M'
  require_match "$file" 'USD 3.00 / 1M'
  require_match "$file" 'USD 0.15 / 1M'
  require_match "$file" 'USD 15.00 / 1M'
  require_match "$file" 'USD 0.075'
  require_match "$file" 'USD 0.105'
  require_match "$file" 'USD 0.150'
  require_match "$file" 'USD 0.159'
  require_match "$file" 'USD 0.189'
  require_match "$file" 'USD 0.321'
  require_match "$file" 'USD 0.375'
  require_match "$file" 'USD 0.450'
  require_match "$file" 'USD 0.747'
  require_no_regex "$file" 'gemini-3\.1-flash-lite|gemini-3\.5-flash([^_-]|$)|gemini-3\.8-flash|事實檢核成本|Fact-checking cost'
done
require_match "models/index.html" '最後更新：2026 年 12 月 6 日'
require_match "en/models/index.html" 'Last updated: December 6, 2026'
require_match "privacy/index.html" '最後更新：2026 年 12 月 6 日'
require_match "privacy/index.html" '在 Trace 1.5 及以上版本用於轉錄、內容整理與分析（Trace 1.4 與先前版本亦用於選用事實檢核）'
require_match "en/privacy/index.html" 'Last updated: December 6, 2026'
require_match "en/privacy/index.html" 'in Trace 1.5 and later, for transcription, organization, and analysis (Trace 1.4 and earlier also used Gemini for optional fact-checking)'

for file in "gemini-api-key/index.html" "en/gemini-api-key/index.html"; do
  require_match "$file" 'href="../models/"'
  require_no_regex "$file" 'gemini-3\.1-flash-lite|1 到 2 小時|1 to 2 hours'
done
require_match "gemini-api-key/index.html" '最後更新：2026 年 12 月 14 日'
require_match "gemini-api-key/index.html" '在 Trace 1.5 及以上版本，為了完成轉錄、會議紀錄整理與分析（Trace 1.4 與先前版本亦包含選用事實檢核）'
require_match "gemini-api-key/index.html" '使用 Gemini 3.5 Transcribe 時，會議背景用於後續分析'
require_match "en/gemini-api-key/index.html" 'Last updated: December 14, 2026'
require_match "en/gemini-api-key/index.html" 'In Trace 1.5 and later, to complete transcription, meeting-note generation, and analysis (Trace 1.4 and earlier also included optional fact-checking)'
require_match "en/gemini-api-key/index.html" 'with Gemini 3.5 Transcribe, meeting background informs the later analysis'
require_match "README.md" '/model-catalog-v2.json'
require_match "README.md" '/model-catalog.json'

require_match "index.html" "href=\"./styles.css?v=${CSS_VERSION}\""
require_match "index.html" 'src="./brand-icon-126.png"'

# App Store listing, share previews and language alternates on every page.
for file in "${required_files[@]}"; do
  require_count "$file" '<meta name="apple-itunes-app" content="app-id=6767938270">' 1
  require_count "$file" '<link rel="canonical"' 1
  require_count "$file" 'hreflang="zh-Hant"' 1
  require_count "$file" 'hreflang="en"' 1
  require_count "$file" 'hreflang="x-default"' 1
  require_match "$file" '<meta property="og:image" content="https://isaac-ys-lin.github.io/meetingpipeline-site/assets/og/trace-og-'
  require_match "$file" '<meta name="twitter:card" content="summary_large_image">'
done
for locale in zh-Hant en-US; do
  require_png "assets/og/trace-og-${locale}-20260928.png"
done
for file in "index.html" "en/index.html"; do
  require_count "$file" 'class="store-link" href="https://apps.apple.com/app/id6767938270"' 3
  require_count "$file" 'class="feature"' 4
  require_match "$file" 'href="#features-title"'
  require_match "$file" 'href="./support/#whats-new-1-5"'
  require_match "$file" 'href="./support/#share-recordings"'
  require_match "$file" 'href="./support/#apple-watch"'
  require_match "$file" '/home-1.5.css?v=20261216-film"'
  locale=zh-Hant
  if [[ "$file" == "en/index.html" ]]; then locale=en-US; fi
  for shot in 02-edit.webp 04-summary.webp watch.png; do
    require_file "assets/trace-1.5/$locale-$shot"
    require_match "$file" "assets/trace-1.5/$locale-$shot"
  done
done
require_match "index.html" 'iPhone、iPad 與 Apple Watch'
require_match "en/index.html" 'iPhone, iPad, and Apple Watch'
require_file "404.html"
for locale in zh-Hant en-US; do
  require_png "assets/gemini-api-key/04-trace-settings-${locale}.png"
done
require_match "gemini-api-key/index.html" '04-trace-settings-zh-Hant.png?v=20261214'
require_match "en/gemini-api-key/index.html" '04-trace-settings-en-US.png?v=20261214'
for file in "support/index.html" "en/support/index.html"; do
  require_match "$file" 'id="symptoms"'
  require_match "$file" 'id="apple-watch"'
  require_match "$file" 'id="failed-job"'
  require_match "$file" 'id="share-recordings"'
  require_count "$file" 'class="link-card" href="#' 9
done
for file in "speaker-analysis/index.html" "en/speaker-analysis/index.html"; do
  require_count "$file" '<li class="flow-step' 4
done
for file in "privacy/index.html" "en/privacy/index.html"; do
  require_match "$file" 'id="at-a-glance"'
  require_count "$file" '<td data-label=' 16
done
for file in "models/index.html" "en/models/index.html"; do
  require_match "$file" 'id="free-tier"'
  require_count "$file" 'class="bar-row"' 12
  require_match "$file" '<details class="method-details" id="method">'
  require_count "$file" 'class="model-card"' 4
done
for file in "gemini-api-key/index.html" "en/gemini-api-key/index.html" "index.html" "en/index.html"; do
  require_match "$file" 'models/#free-tier"'
done
require_file "sitemap.xml"
require_count "sitemap.xml" '<loc>' 12
require_match "404.html" "href=\"/meetingpipeline-site/styles.css?v=${CSS_VERSION}\""

# Homepage promo videos: dated filenames act as the cache key, so a re-render
# must ship under a new name instead of overwriting a published file.
for locale in zh-Hant en-US; do
  require_file "assets/video/trace-launch-${locale}-20261216-web.mp4"
  require_file "assets/video/trace-launch-${locale}-20261216-product.jpg"
done
require_match "index.html" 'src="./assets/video/trace-launch-zh-Hant-20261216-web.mp4"'
require_match "index.html" 'poster="./assets/video/trace-launch-zh-Hant-20261216-product.jpg"'
require_match "en/index.html" 'src="../assets/video/trace-launch-en-US-20261216-web.mp4"'
require_match "en/index.html" 'poster="../assets/video/trace-launch-en-US-20261216-product.jpg"'
for file in "index.html" "en/index.html"; do
  require_match "$file" '<video controls playsinline preload="none"'
  require_no_regex "$file" '<video[^>]*autoplay'
done

for file in "${required_files[@]}"; do
  brand_lockup_count=2
  if [[ "$file" == "index.html" || "$file" == "en/index.html" ]]; then
    require_count "$file" '<h1 id="page-title">' 1
    require_match "$file" 'href="#film"'
    require_match "$file" 'id="film" aria-labelledby="film-title"'
    require_match "$file" 'id="promo-video-description"'
    require_regex "$file" '(?s)class="intro".*class="promo-video".*class="features"'
    require_no_regex "$file" '<script'
  fi
  require_match "$file" 'aria-label="Trace Audio Notes &amp; Insights home"'
  require_count "$file" 'class="brand-signature"' "$brand_lockup_count"
  require_count "$file" 'class="brand-descriptor"' "$brand_lockup_count"
  require_count "$file" '> Audio Notes &amp; Insights</span>' "$brand_lockup_count"
  require_no_regex "$file" '<span class="brand-descriptor">:'
done

for asset in \
  '01-ai-studio-api-keys-redacted.png?v=20260715-safe-crop' \
  '02-create-key-redacted.png?v=20260715-safe-crop' \
  '03-active-limits-redacted.png?v=20260715-safe-crop'; do
  require_match "gemini-api-key/index.html" "${asset}"
  require_match "en/gemini-api-key/index.html" "${asset}"
done
require_png "assets/gemini-api-key/01-ai-studio-api-keys-redacted.png"
require_png "assets/gemini-api-key/02-create-key-redacted.png"
require_png "assets/gemini-api-key/03-active-limits-redacted.png"
require_sha256 "assets/gemini-api-key/01-ai-studio-api-keys-redacted.png" "bbe85e340fdf23db9f5c2e25ac190fef1c8e3d62a629f69421e6aa523178f051"
require_sha256 "assets/gemini-api-key/02-create-key-redacted.png" "5619ea8b55e919873c744eb11f0cc19a2f4fee8c0d1d5146201f0ca5af21d901"
require_sha256 "assets/gemini-api-key/03-active-limits-redacted.png" "77d2c61f02ec87dcc574995827841e6135bb8153ecb72911f66d8c0f5036464e"
require_no_regex "gemini-api-key/index.html" '20260523-crop'
require_no_regex "en/gemini-api-key/index.html" '20260523-crop'
require_match "gemini-api-key/index.html" '帳務與實際用量資料未入鏡'
require_match "en/gemini-api-key/index.html" 'project, billing, and actual usage data are outside the crop'
require_count "gemini-api-key/index.html" 'class="guide-figure guide-figure--dialog"' 1
require_count "en/gemini-api-key/index.html" 'class="guide-figure guide-figure--dialog"' 1

zh_nested_pages=(gemini-api-key/index.html models/index.html speaker-analysis/index.html privacy/index.html support/index.html)
for file in "${zh_nested_pages[@]}"; do
  require_match "$file" "href=\"../styles.css?v=${CSS_VERSION}\""
  require_match "$file" 'src="../brand-icon-126.png"'
done

require_match "gemini-api-key/index.html" 'class="language-switch" href="../en/gemini-api-key/"'
require_match "models/index.html" 'class="language-switch" href="../en/models/"'
require_match "speaker-analysis/index.html" 'class="language-switch" href="../en/speaker-analysis/"'
require_match "privacy/index.html" 'class="language-switch" href="../en/privacy/"'
require_match "support/index.html" 'class="language-switch" href="../en/support/"'

zh_pages=(index.html gemini-api-key/index.html models/index.html speaker-analysis/index.html privacy/index.html support/index.html)
for file in "${zh_pages[@]}"; do
  require_match "$file" 'gemini-api-key/'
  require_match "$file" 'models/'
  require_match "$file" 'privacy/'
  require_match "$file" 'support/'
done

en_pages=(en/index.html en/gemini-api-key/index.html en/models/index.html en/speaker-analysis/index.html en/privacy/index.html en/support/index.html)
for file in "${en_pages[@]}"; do
  require_match "$file" 'gemini-api-key/'
  require_match "$file" 'models/'
  require_match "$file" 'privacy/'
  require_match "$file" 'support/'
done

require_match "en/index.html" "href=\"../styles.css?v=${CSS_VERSION}\""
require_match "en/index.html" 'src="../brand-icon-126.png"'

en_nested_pages=(en/gemini-api-key/index.html en/models/index.html en/speaker-analysis/index.html en/privacy/index.html en/support/index.html)
for file in "${en_nested_pages[@]}"; do
  require_match "$file" "href=\"../../styles.css?v=${CSS_VERSION}\""
  require_match "$file" 'src="../../brand-icon-126.png"'
done

require_match "index.html" 'href="./speaker-analysis/"'
require_match "en/index.html" 'href="./speaker-analysis/"'
require_match "speaker-analysis/index.html" '這項增強不會改寫你說過的內容，也不會因本機分析再次上傳音訊'
require_match "speaker-analysis/index.html" 'Gemini 轉錄與整理功能並不是完全離線'
require_match "speaker-analysis/index.html" '1ed7a662fdc7109e36d822db793ee6eebdaf8594'
require_match "en/speaker-analysis/index.html" 'This enhancement does not rewrite what was said or upload the audio again'
require_match "en/speaker-analysis/index.html" "Gemini transcription and analysis features are not fully offline"
require_match "en/speaker-analysis/index.html" '1ed7a662fdc7109e36d822db793ee6eebdaf8594'

# Trace's web design contract mirrors the app's semantic palette and typography.
for token in \
  '--canvas: #ECEAE5;' \
  '--paper: #F7F5F1;' \
  '--panel: #FFFFFF;' \
  '--ivory: #FBFAF6;' \
  '--ink: #171717;' \
  '--muted: #64645B;' \
  '--line: #DCDAD2;' \
  '--teal: #1F6F8B;' \
  '--teal-soft: #DFEFEF;' \
  '--record-soft: #EEE9E0;' \
  '--success: #298C45;' \
  '--warning: #B85309;' \
  '--copper: #B86445;'; do
  require_match "styles.css" "$token"
done

require_match "styles.css" '--font-serif: ui-serif, "Iowan Old Style", "Palatino Linotype", "Songti TC", serif;'
require_match "styles.css" '--font-brand: "Baskerville-SemiBold", "Baskerville", ui-serif, serif;'
require_match "styles.css" '--font-sans: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang TC", sans-serif;'
require_match "styles.css" 'font-family: var(--font-serif);'
require_match "styles.css" 'font-family: var(--font-sans);'
require_match "styles.css" '.trace-rail'
require_match "styles.css" 'background: var(--canvas);'
require_match "styles.css" 'background: var(--paper);'
require_regex "styles.css" '(?s)\.brand \{.*?font-family: var\(--font-brand\);.*?font-size: 28px;.*?gap: 12px;'
require_regex "styles.css" '(?s)\.brand-lockup \{.*?align-items: baseline;.*?display: inline-flex;.*?white-space: nowrap;'
require_regex "styles.css" '(?s)\.brand-descriptor \{.*?color: var\(--teal\);.*?font-family: var\(--font-sans\);.*?font-weight: 600;.*?margin-inline-start: 0\.15em;'
# Headings follow the app's SwiftUI title tokens (system serif, semibold);
# small labels follow its pageSubtitle token (sans semibold), so only code uses mono.
require_regex "styles.css" '(?s)h3 \{.*?font-family: var\(--font-serif\);.*?font-weight: 600;'
require_count "styles.css" 'font-family: var(--font-mono);' 1
require_regex "styles.css" '(?s)\.content h1 \{.*?font-family: var\(--font-serif\);'
require_regex "styles.css" '(?s)h2 \{.*?border-inline-start: 2px solid var\(--teal\);.*?font-family: var\(--font-serif\);'
require_no_regex "styles.css" '\.trace-rail::before|\.trace-rail::after'
require_match "styles.css" '@media (prefers-color-scheme: dark)'
for token in \
  '--canvas: #0C0E0E;' \
  '--paper: #121414;' \
  '--panel: #1E2121;' \
  '--ivory: #181A1A;' \
  '--ink: #F0F0E8;' \
  '--muted: #B0B5AF;' \
  '--line: #3F4443;' \
  '--teal: #68C5D1;' \
  '--teal-soft: #203C40;' \
  '--record-soft: #32302B;' \
  '--success: #6BD18A;' \
  '--warning: #EA9F50;' \
  '--copper: #D37B56;'; do
  require_regex "styles.css" "(?s)@media \\(prefers-color-scheme: dark\\).*?${token}"
done
require_match "styles.css" '@media (prefers-reduced-motion: reduce)'

require_match "index.html" 'class="trace-rail"'
require_match "en/index.html" 'class="trace-rail"'

for file in "${required_files[@]}"; do
  require_match "$file" 'class="brand-icon"'
  require_match "$file" 'width="42" height="42"'
done

for label in '錯誤' '常見意思' '你可以做什麼'; do
  require_count "support/index.html" "data-label=\"${label}\"" 7
done
for label in 'Error' 'Common meaning' 'What to try'; do
  require_count "en/support/index.html" "data-label=\"${label}\"" 7
done

for page in support/index.html en/support/index.html; do
  for anchor in gemini-errors recording-recovery gemini-incomplete gemini-network gemini-quota gemini-access gemini-model gemini-service gemini-request; do
    require_match "$page" "id=\"${anchor}\""
  done
done

require_absent "favicon.svg"
for file in "${required_files[@]}"; do
  require_no_regex "$file" 'MeetingPipeline|(^|[^[:alnum:]_])MP([^[:alnum:]_]|$)'
done
while IFS= read -r file; do
  require_no_regex "$file" 'MeetingPipeline|(^|[^[:alnum:]_])MP([^[:alnum:]_]|$)'
done < <(find . -type f -name '*.svg' -not -path './.git/*' -print)

require_match "gemini-api-key/index.html" '會議背景'
require_match "en/gemini-api-key/index.html" 'meeting background'
require_match "gemini-api-key/index.html" 'https://ai.google.dev/gemini-api/docs/audio'
require_match "en/gemini-api-key/index.html" 'https://ai.google.dev/gemini-api/docs/audio'

if [[ "$MODE" == "full" ]]; then
  require_match "support/index.html" 'id="gemini-errors"'
  require_match "en/support/index.html" 'id="gemini-errors"'
  for token in 'HTTP 400' 'HTTP 403' 'HTTP 404' 'HTTP 429' 'HTTP 500' 'HTTP 503' 'HTTP 504' 'Google Gemini API'; do
    require_match "support/index.html" "$token"
    require_match "en/support/index.html" "$token"
  done
  require_match "support/index.html" 'https://ai.google.dev/gemini-api/docs/troubleshooting'
  require_match "en/support/index.html" 'https://ai.google.dev/gemini-api/docs/troubleshooting'
fi

require_match "models/index.html" '不支援自訂詞彙提示'
require_match "en/models/index.html" 'does not support custom vocabulary alongside timestamps'
require_match "models/index.html" 'https://ai.google.dev/gemini-api/docs/transcribe#custom-vocabulary'
require_match "en/models/index.html" 'https://ai.google.dev/gemini-api/docs/transcribe#custom-vocabulary'

if tidy_cmd="$(find_tidy_html5)"; then
  for file in "${required_files[@]}"; do
    tidy_output="$("$tidy_cmd" -errors -q "$file" 2>&1 >/dev/null || true)"
    if printf '%s\n' "$tidy_output" | rg -q '(^| )Error:'; then
      printf '%s\n' "$tidy_output" >&2
      exit 1
    fi
  done
else
  echo "SKIP: tidy-html5 is not installed or PATH tidy is legacy; install tidy-html5 for stricter HTML validation."
fi
