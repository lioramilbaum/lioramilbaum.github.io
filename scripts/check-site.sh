#!/usr/bin/env bash
set -euo pipefail

site="${1:-_site}"

page="$site/index.html"
fail() {
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
    echo "::error file=${2:-README.md}::$1"
  else
    echo "error: $1" >&2
  fi
  exit 1
}

test -f "$page" || fail "homepage was not built at $page"

for heading in "Platform Engineering" "DevOps" "AI" "Open Source"; do
  grep -Eq "<h2[^>]*>${heading}</h2>" "$page" \
    || fail "missing topic section: ## ${heading}"
done

if grep -Eq '<h2[^>]*>Documentation</h2>' "$page"; then
  fail "legacy '## Documentation' section should be replaced by topic sections"
fi

section() { sed -n "/<h2[^>]*>$1<\/h2>/,/<h2/p" "$page"; }
# The checks below read from a here-string, not a pipe: grep -q exits at its first match, and
# under pipefail the producer's SIGPIPE would then fail a check that passed.

grep -q 'href="/docs/edge-appliance/glossary.html"' <<<"$(section "Platform Engineering")" \
  || fail "Edge Appliance glossary link missing from Platform Engineering"
test -f "$site/docs/edge-appliance/glossary.html" \
  || fail "glossary page was not built"

grep -q 'href="https://lmilbaum.substack.com/"' <<<"$(section "Platform Engineering")" \
  || fail "blog link missing from Platform Engineering"
grep -q 'href="https://lmilbaum.substack.com/p/it-started-with-a-kubernetes-upgrade"' <<<"$(section "Platform Engineering")" \
  || fail "Edge Appliance series link missing from Platform Engineering"

grep -q 'href="https://github.com/lioramilbaum/projectmesh"' <<<"$(section "AI")" \
  || fail "projectmesh link missing from AI"

grep -q 'href="/docs/qodo-software-factory-hackathon/"' <<<"$(section "AI")" \
  || fail "Qodo hackathon page link missing from AI"

grep -q 'href="/docs/shipped-26/"' <<<"$(section "Open Source")" \
  || fail "Shipped '26 page link missing from Open Source" docs/shipped-26.md

grep -Eq '<h2[^>]*>News</h2>' "$page" || fail "missing section: ## News"
# Everything above the Platform Engineering heading must hold the News heading.
grep -Eq '<h2[^>]*>News</h2>' <<<"$(sed '/<h2[^>]*>Platform Engineering<\/h2>/,$d' "$page")" \
  || fail "## News must come before ## Platform Engineering"

grep -Eq '<ul[^>]* class="news"' <<<"$(section "News")" \
  || fail "News list lacks the news class ({: .news})"
# The date line's colours, light and dark, as the tagline's (the layout's style block).
styles=$(tr '\n' ' ' < "$page")
grep -Eq '\.news[^{}]*\{[^}]*color: #666;' <<<"$styles" \
  || fail "no .news rule with color #666 in the homepage styles" _layouts/home.html
grep -Eq '@media \(prefers-color-scheme: dark\)[[:space:]]*\{[[:space:]]*\.news[^{}]*\{[^}]*color: #999;' <<<"$styles" \
  || fail "no dark-mode .news rule with color #999 in the homepage styles" _layouts/home.html

advantech='https://www.advantech.com/hi-in/resources/industry-focus/deploying-edge-ai-across-heterogeneous-hardware-from-compatibility-to-controlled-composition'
grep -Fq "href=\"$advantech\"" <<<"$(section "News")" \
  || fail "Advantech article link missing from News"
grep -Fq 'Nov 10, 2026 · Advantech' <<<"$(section "News")" \
  || fail "Advantech article's date and publisher line (Nov 10, 2026 · Advantech) missing from News"

newsletter='https://www.linkedin.com/posts/advantech-industrialai-aiagents-ugcPost-7534460840620511233-MH78/'
grep -Fq "href=\"$newsletter\"" <<<"$(section "News")" \
  || fail "Advantech LinkedIn newsletter link missing from News"
grep -Fq 'Dec 4, 2026 · Advantech' <<<"$(section "News")" \
  || fail "Advantech LinkedIn newsletter date and publisher missing from News"

# Happy Sunday #2 is newer than the Advantech entry, so it comes above it
# (newest first); a newer entry may still go above both. One News item per line.
luma='https://luma.com/x53cwkbd'
items=$(section "News" | sed -n '/<ul[^>]* class="news"/,/<\/ul>/p' | tr '\n' ' ')
items=${items//<li/$'\n'<li}
happy=$(grep -F "href=\"$luma\"" <<<"$items" || true)
[[ -n "$happy" ]] || fail "Happy Sunday #2 Luma link ($luma) missing from News"
grep -Fq '<p>Nov 15, 2026</p>' <<<"$happy" \
  || fail "Happy Sunday #2 News entry lacks its date line (Nov 15, 2026)"
grep -Fq 'Happy Sunday: a monthly 30-minute online meetup for people in tech' <<<"$happy" \
  || fail "Happy Sunday #2 News entry's summary does not name Happy Sunday as a monthly online meetup for people in tech"
happy_n=$(grep -nF "href=\"$luma\"" <<<"$items" | head -n 1 | cut -d: -f1)
advantech_n=$(grep -nF "href=\"$advantech\"" <<<"$items" | head -n 1 | cut -d: -f1 || true)
[[ -n "$advantech_n" ]] || fail "Advantech article link missing from the News list"
(( happy_n < advantech_n )) \
  || fail "Happy Sunday #2 News entry must come above the Advantech entry (newest first)"
newsletter_n=$(grep -nF "href=\"$newsletter\"" <<<"$items" | head -n 1 | cut -d: -f1 || true)
[[ -n "$newsletter_n" ]] || fail "Advantech LinkedIn newsletter link missing from News list"
(( newsletter_n < happy_n )) \
  || fail "Advantech LinkedIn newsletter must appear above older News items (newest first)"

entries=$(section "News" | sed -n '/<ul[^>]* class="news"/,/<\/ul>/p' | grep -oE '<li[ >]' | wc -l || true)
(( entries >= 1 )) || fail "News list has no entries"
(( entries <= 5 )) || fail "News list has $entries entries; the cap is 5"

# One identity: the tagline is a single line, not a list of roles, and the
# positioning line sits above News.
grep -Eq '<p class="tagline">[^|<]+</p>' "$page" \
  || fail "tagline is empty or a '|' list of roles; keep one identity"
grep -Fq '<strong>Practical platforms. Open collaboration.</strong>' <<<"$(sed '/<h2[^>]*>News<\/h2>/,$d' "$page")" \
  || fail "positioning line (Practical platforms. Open collaboration.) missing above ## News"
grep -Fq '<meta name="viewport" content="width=device-width, initial-scale=1">' "$page" \
  || fail "viewport meta tag missing from the homepage" _layouts/home.html

# The LinkedIn followers line: one line under the social links, between the nav and <main>
# (AGENTS.md rule 3). Its number and date are the owner's, from _data/linkedin.yml, so this checks
# their format, not their values. Invalid data hides the line; scripts/test-site.sh proves that.
followers_re='<p class="followers"><a href="https://linkedin\.com/in/lmilbaum" rel="me noopener">[1-9][0-9]{0,2}(,[0-9]{3})* LinkedIn followers · as of [A-Z][a-z]{2} [1-9][0-9]?, [0-9]{4}</a></p>'
mentions=$(grep -oE 'class="followers"|LinkedIn followers' "$page" | wc -l || true)
if (( mentions == 0 )); then
  fail "LinkedIn followers line missing from the homepage (_data/linkedin.yml needs followers, a positive integer, and as_of, YYYY-MM-DD)" _layouts/home.html
fi
exact=$(grep -oE "$followers_re" "$page" | wc -l || true)
(( exact == 1 && mentions == 2 )) || fail "malformed LinkedIn followers line on the homepage" _layouts/home.html
social_nav=$(sed -n '/<nav aria-label="Social links">/,/<\/nav>/p' "$page" | sed 's|</nav>.*|</nav>|')
grep -Fq followers <<<"$social_nav" && fail "LinkedIn followers line inside the social links nav" _layouts/home.html
below_nav=$(sed -n '/<\/nav>/,/<main id="main"/p' "$page")
inside=$(grep -oE "$followers_re" <<<"$below_nav" | wc -l || true)
(( inside == 1 )) || fail "LinkedIn followers line is not between the social links and <main>" _layouts/home.html
# The link's colours, light and dark, as the content links' (the layout's style block).
grep -Eq '\.followers a[^{}]*\{[^}]*color: #0366d6;' <<<"$styles" \
  || fail "no .followers a rule with color #0366d6 in the homepage styles" _layouts/home.html
grep -Eq '@media \(prefers-color-scheme: dark\)[[:space:]]*\{[[:space:]]*\.followers a[^{}]*\{[^}]*color: #58a6ff;' <<<"$styles" \
  || fail "no dark-mode .followers a rule with color #58a6ff in the homepage styles" _layouts/home.html

# The homepage's fonts are self-hosted (AGENTS.md rule 4): each @font-face and each preload names
# a built file under /assets/fonts/, and each family ships its licence.
faces=$(grep -oE 'src: url\("[^"]*"\)' "$page" | sed -E 's/.*"([^"]*)".*/\1/' || true)
expected_faces=$(printf '%s\n' /assets/fonts/unbounded.woff2 /assets/fonts/inter-tight.woff2 /assets/fonts/jetbrains-mono.woff2)
[[ "$faces" == "$expected_faces" ]] \
  || fail "homepage @font-face files are not the three self-hosted fonts (got: ${faces//$'\n'/ })" _layouts/home.html
preloads=$(grep -oE '<link rel="preload" href="[^"]*"' "$page" | sed -E 's/.*href="([^"]*)"/\1/' || true)
[[ -n "$preloads" ]] || fail "font preloads missing from the homepage" _layouts/home.html
while IFS= read -r font; do
  grep -Fxq "$font" <<<"$faces" || fail "preloaded file is not one of the homepage's fonts: $font" _layouts/home.html
done <<<"$preloads"
while IFS= read -r font; do
  test -s "$site$font" || fail "font file was not built: $font" _layouts/home.html
  test -s "$site${font%.woff2}-OFL.txt" || fail "font licence was not built: ${font%.woff2}-OFL.txt" _layouts/home.html
done <<<"$faces"

# The section links each point at a heading's id, so a renamed heading cannot leave a dead link.
section_nav=$(sed -n '/<nav class="sections" aria-label="Sections">/,/<\/nav>/p' "$page")
targets=$(grep -oE 'href="#[^"]+"' <<<"$section_nav" | sed -E 's/href="#([^"]+)"/\1/' || true)
[[ "$targets" == $'news\nfeatured-work\nlets-work-together\nplatform-engineering' ]] \
  || fail "section links must be News, Work, Contact, Topics (got: ${targets//$'\n'/ })" _layouts/home.html
while IFS= read -r id; do
  grep -Eq "<h2[^>]* id=\"$id\"" "$page" || fail "section link #$id has no matching heading on the homepage" _layouts/home.html
done <<<"$targets"

# The background is decoration: hidden from assistive technology, with its four layers.
scene=$(sed -n '/<div class="scene" aria-hidden="true">/,/<\/div>/p' "$page")
layers=$(grep -oE '<path class="t[1-4]"' <<<"$scene" | wc -l || true)
(( layers == 4 )) || fail "homepage background has $layers layers inside an aria-hidden .scene; it needs 4" _layouts/home.html

# Featured work and the next steps come after News and before the topic sections.
# kramdown renders the apostrophe in "Let's" as a typographic quote, so match any.
together_h='Let[^<]*s work together'
order=$(grep -oE "<h2[^>]*>(News|Featured work|${together_h}|Platform Engineering)</h2>" "$page" \
  | sed -E 's/<[^>]*>//g; s/^Let.*/Together/' | tr '\n' '|' || true)
[[ "$order" == "News|Featured work|Together|Platform Engineering|" ]] \
  || fail "sections must run News, Featured work, Let's work together, Platform Engineering (got: ${order})"

featured=$(section "Featured work")
grep -Eq '<ul[^>]* class="news"' <<<"$featured" \
  || fail "Featured work list lacks the news class ({: .news}) for its label lines"
# Check each item on its own, so a duplicate in one item cannot hide a gap in another.
rest=$(sed -n '/<ul[^>]* class="news"/,/<\/ul>/p' <<<"$featured" | tr '\n' ' ')
items=()
while [[ "$rest" == *"<li"* ]]; do
  rest=${rest#*<li}
  items+=("${rest%%</li>*}")
done
(( ${#items[@]} == 4 )) || fail "Featured work has ${#items[@]} items; it needs 4"
# Completed work says so; ongoing work is labelled ongoing.
labels=('Article · Published Nov 10, 2026' 'Project · Ongoing' 'Experiment · Ongoing' 'Project · Ongoing')
hrefs=("$advantech" https://github.com/lioramilbaum/projectmesh /docs/qodo-software-factory-hackathon/ /docs/port-contribution-hub/)
for i in "${!labels[@]}"; do
  item=${items[i]} label=${labels[i]}
  grep -Fq "<p>$label" <<<"$item" \
    || fail "Featured work item $((i + 1)) lacks its label line: $label"
  grep -Fq "href=\"${hrefs[i]}\"" <<<"$item" \
    || fail "Featured work item $((i + 1)) ($label) lacks its link: ${hrefs[i]}"
  for part in 'Problem:' 'My contribution:' 'Outcome( so far)?:'; do
    n=$(grep -oE "<strong>$part</strong>" <<<"$item" | wc -l || true)
    (( n == 1 )) || fail "Featured work item $((i + 1)) ($label) has $n '${part%%(*}' paragraphs; it needs one"
  done
done

together=$(section "$together_h")
for path in \
  'Employers:</strong>[^<]*<a href="https://linkedin\.com/in/lmilbaum">' \
  'Clients:</strong>[^<]*<a href="https://linkedin\.com/in/lmilbaum">' \
  'Collaborators:</strong>.*href="https://github\.com/lmilbaum"' \
  'Collaborators:</strong>.*href="https://github\.com/lioramilbaum/lioramilbaum\.github\.io/issues"'; do
  grep -Eq "<li><strong>$path" <<<"$together" \
    || fail "Let's work together lacks a next step: ${path%%:*} (${path#*href=})"
done

# No placeholder sections: every topic section holds at least one link.
if grep -Eqi 'coming soon' "$page"; then
  fail "placeholder 'Coming soon' text on the homepage"
fi
for heading in "Platform Engineering" "DevOps" "AI" "Open Source"; do
  grep -q '<a href=' <<<"$(section "$heading")" || fail "## ${heading} has no link; no empty sections"
done
# The #rules anchor keeps the href from ending in .md, which the check below rejects.
grep -Fq 'href="https://github.com/lioramilbaum/lioramilbaum.github.io/blob/main/AGENTS.md#rules"' <<<"$(section "DevOps")" \
  || fail "AGENTS.md link missing from DevOps"
grep -Fq 'href="https://github.com/lioramilbaum/lioramilbaum.github.io"' <<<"$(section "Open Source")" \
  || fail "site repository link missing from Open Source"

if grep -Eq 'href="[^"]*\.md"' "$page"; then
  fail "unrewritten .md link on homepage (jekyll-relative-links)"
fi

hackathon="$site/docs/qodo-software-factory-hackathon/index.html"
hackathon_md=docs/qodo-software-factory-hackathon.md
test -f "$hackathon" || fail "hackathon page was not built" "$hackathon_md"

for u in \
  https://www.qodo.ai \
  https://hackathon.qodo.ai/ \
  https://hackathon.qodo.ai/challenges/ \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/2#discussioncomment-19397091 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/4#discussioncomment-19456803 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/5#discussioncomment-19469556 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/6#discussioncomment-19501367 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/7#discussioncomment-19599476 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/8#discussioncomment-19607588 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/9#discussioncomment-19618604 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/10#discussioncomment-19620358 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/11#discussioncomment-19646046 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/12#discussioncomment-19647866 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/13#discussioncomment-19655053 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/14#discussioncomment-19820008 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/15#discussioncomment-19859543 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/16#discussioncomment-19864914 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/17#discussioncomment-19879890 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/18#discussioncomment-19884457 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/19#discussioncomment-19889971 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/20#discussioncomment-19890666 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/21#discussioncomment-19925544 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/22#discussioncomment-19955747 \
  https://github.com/qodo-hackathon/software-factory-hackathon/discussions/23#discussioncomment-20044052 \
  https://github.com/lioramilbaum/lioramilbaum.github.io/blob/main/AGENTS.md \
  https://github.com/lioramilbaum/lioramilbaum.github.io/tree/00bd7e8fa7f51d901d8b1535a591a5ac1b2bf7cd/deliveries; do
  grep -Fq "href=\"$u\"" "$hackathon" || fail "hackathon page link missing: $u" "$hackathon_md"
done

# Relative hrefs only: absolute URLs such as the AGENTS.md link end in .md too.
if grep -Eq 'href="[^":]*\.md"' "$hackathon"; then
  fail "unrewritten .md link on hackathon page (jekyll-relative-links)" "$hackathon_md"
fi

grep -Eq '<meta property="og:title" content="[^"]*[Hh]ackathon[^"]*">' "$hackathon" \
  || fail "hackathon og:title missing" "$hackathon_md"
grep -Eq '<meta property="og:description" content="[^"]*[Hh]ackathon[^"]*">' "$hackathon" \
  || fail "hackathon og:description missing" "$hackathon_md"
grep -Fq '<meta property="og:image" content="https://lioramilbaum.com/assets/images/profile.jpg">' "$hackathon" \
  || fail "hackathon og:image missing" "$hackathon_md"

# How a change ships (issue #146): a section a link can target, with the six steps in order,
# the diagram with its alt text, the three sub-sections, the "doesn't work yet" list and its links.
how=$(sed -n '/<h2 id="how-a-change-ships">How a change ships<\/h2>/,/<h2/p' "$hackathon")
[[ -n "$how" ]] || fail "hackathon page: How a change ships section missing (#how-a-change-ships)" "$hackathon_md"
# The steps are the section's first numbered list (<ol>). A lead counts only as the bold opening of an item.
steps=$(awk '/<ol>/{f=1} f{print} /<\/ol>/{if(f) exit}' <<<"$how")
prev=0
for lead in \
  "A ticket with acceptance criteria. I write it." \
  "A plan. I approve it." \
  "Implement and review. Agents do this." \
  "One commit, one pull request. CI and Qodo check it." \
  "The approval workflow. Qodo runs it." \
  "Merge. I press the button."; do
  line=$(grep -nF -- "<li><strong>$lead</strong>" <<<"$steps" | head -1 | cut -d: -f1 || true)
  [[ -n "$line" ]] || fail "hackathon page: How a change ships step not an item of the numbered list: $lead" "$hackathon_md"
  (( line > prev )) || fail "hackathon page: How a change ships steps are out of order at: $lead" "$hackathon_md"
  prev=$line
done
grep -Fq 'I decide at three points.' <<<"$how" \
  || fail "hackathon page: How a change ships lacks the line 'I decide at three points.'" "$hackathon_md"
img=$(grep -Eo '<img [^>]*how-a-change-ships\.png[^>]*>' <<<"$how" || true)
[[ -n "$img" ]] || fail "hackathon page: How a change ships diagram image missing from the section" "$hackathon_md"
grep -Fq 'src="/assets/images/how-a-change-ships.png"' <<<"$img" \
  || fail "hackathon page: diagram image src is not /assets/images/how-a-change-ships.png" "$hackathon_md"
grep -Fq 'alt="Diagram of the six steps listed below. The three where I decide, steps 1, 2 and 6, are outlined in amber."' <<<"$img" \
  || fail "hackathon page: diagram alt text is not the expected text" "$hackathon_md"
img_line=$(grep -n 'how-a-change-ships\.png' <<<"$how" | head -1 | cut -d: -f1 || true)
ol_line=$(grep -n '<ol>' <<<"$how" | head -1 | cut -d: -f1 || true)
(( img_line < ol_line )) || fail "hackathon page: the diagram must come before the list of steps" "$hackathon_md"
diagram="$site/assets/images/how-a-change-ships.png"
test -f "$diagram" || fail "diagram image not built: $diagram" "$hackathon_md"
(( $(wc -c < "$diagram") <= 307200 )) || fail "diagram image is larger than 300 KB: $diagram" "$hackathon_md"
for id in this-weeks-catch the-lesson-i-keep-relearning what-doesnt-work-yet; do
  grep -Fq "<h3 id=\"$id\"" <<<"$how" || fail "hackathon page: How a change ships lacks sub-heading #$id" "$hackathon_md"
done
doesnt=$(sed -n '/<h3 id="what-doesnt-work-yet"/,$p' <<<"$how")
items=$(grep -c '<li>' <<<"$doesnt" || true)
(( items >= 3 )) || fail "hackathon page: What doesn't work yet lists $items items; it needs at least 3" "$hackathon_md"
grep -Fq 'href="https://github.com/lioramilbaum/lioramilbaum.github.io/pull/138"' <<<"$how" \
  || fail "hackathon page: How a change ships link missing: https://github.com/lioramilbaum/lioramilbaum.github.io/pull/138" "$hackathon_md"
grep -Fq 'href="https://github.com/lioramilbaum/lioramilbaum.github.io/issues/67"' <<<"$doesnt" \
  || fail "hackathon page: link to issues/67 is missing from What doesn't work yet" "$hackathon_md"

share='https://www.linkedin.com/sharing/share-offsite/?url=https%3A%2F%2Flioramilbaum.com%2Fdocs%2Fqodo-software-factory-hackathon%2F'
# One closed <details class="share">: a generic Share button and a list of networks. Assumes the
# <summary> and each entry's anchor sit on one line, which _layouts/docs.html keeps on purpose.
share_block=$(sed -n '/<details class="share">/,/<\/details>/p' "$hackathon")
[[ -n "$share_block" ]] || fail "share button missing: no closed <details class=\"share\"> on the hackathon page" _layouts/docs.html
share_count=$(grep -o 'class="share"' "$hackathon" | wc -l || true)
(( share_count == 1 )) || fail "hackathon page has $share_count share blocks, not 1" _layouts/docs.html
share_button=$(grep -o '<summary>.*</summary>' <<<"$share_block" || true)
[[ "$share_button" == *'<svg aria-hidden="true"'* ]] || fail "share button has no aria-hidden svg icon" _layouts/docs.html
share_nodes=$(grep -o '<circle' <<<"$share_button" | wc -l || true)
(( share_nodes == 3 )) || fail "share icon is not the three connected nodes" _layouts/docs.html
if grep -qi 'linkedin' <<<"$share_button"; then
  fail "share button carries LinkedIn branding" _layouts/docs.html
fi
# The tag has no attributes, so the text left without the icon is the accessible name.
share_text="${share_button%%<svg*}${share_button#*</svg>}"
[[ "$share_text" == '<summary>Share</summary>' ]] || fail "share button's name is not 'Share': $share_text" _layouts/docs.html
share_entries=$(grep -o '<li' <<<"$share_block" | wc -l || true)
share_links=$(grep -o '<a ' <<<"$share_block" | wc -l || true)
share_urls=$(grep -o 'share-offsite' "$hackathon" | wc -l || true)
(( share_entries == 1 && share_links == 1 && share_urls == 1 )) \
  || fail "share list needs exactly one entry: found $share_entries items, $share_links links, $share_urls share URLs on the page" _layouts/docs.html
share_anchor=$(grep -o '<a [^>]*>[^<]*</a>' <<<"$share_block" || true)
share_tag="${share_anchor%%>*}>"
for attr in "href=\"$share\"" 'target="_blank"' 'rel="noopener noreferrer"' 'aria-label="LinkedIn (opens in a new tab)"'; do
  grep -Fq "$attr" <<<"$share_tag" || fail "LinkedIn share entry lacks $attr" _layouts/docs.html
done
[[ "$share_anchor" == *'>LinkedIn</a>' ]] || fail "share entry's text is not 'LinkedIn'" _layouts/docs.html
grep -Fq '.share summary::-webkit-details-marker { display: none; }' "$hackathon" \
  || fail "share button does not hide Safari's disclosure triangle" _layouts/docs.html

if grep -Eq 'share-offsite|\.share[ {]|class="share"' "$site/docs/edge-appliance/glossary.html"; then
  fail "share button rendered on a page that did not opt in" _layouts/docs.html
fi

if grep -qi '<script' "$hackathon"; then
  fail "script on hackathon page" "$hackathon_md"
fi
if grep -Eqi '<link[^>]*stylesheet' "$hackathon"; then
  fail "external stylesheet on hackathon page" "$hackathon_md"
fi
if grep -Eqi '@import|@font-face|fonts\.googleapis\.com|fonts\.gstatic\.com|use\.typekit\.net' "$hackathon"; then
  fail "external font or stylesheet import on hackathon page" "$hackathon_md"
fi

# Tools I Investigate: the homepage links the index, and every entry page states
# its status and last-updated date and is listed on the index.
grep -Fq 'href="/docs/tools/"' <<<"$(section "Platform Engineering")" \
  || fail "Tools I Investigate link missing from Platform Engineering"
tools="$site/docs/tools/index.html"
tools_md=docs/tools/index.md
test -f "$tools" || fail "Tools I Investigate page was not built" "$tools_md"
grep -Eq '<h1[^>]*>Tools I Investigate</h1>' "$tools" \
  || fail "Tools I Investigate page lacks its heading" "$tools_md"
grep -Fq 'Investigating a tool is not an endorsement.' "$tools" \
  || fail "Tools I Investigate page lacks its no-endorsement line" "$tools_md"
grep -Fq '<meta name="viewport" content="width=device-width, initial-scale=1">' "$tools" \
  || fail "viewport meta tag missing from the Tools I Investigate page" _layouts/docs.html
if grep -Eq 'href="[^":]*\.md"' "$tools"; then
  fail "unrewritten .md link on the Tools I Investigate page (jekyll-relative-links)" "$tools_md"
fi
for p in docs/tools/_template.html docs/tools/_template.md docs/tools/_template/index.html; do
  test ! -e "$site/$p" || fail "the tools entry template was published: $p" docs/tools/_template.md
done
shopt -s nullglob
tool_pages=("$site"/docs/tools/*.html "$site"/docs/tools/*/index.html)
shopt -u nullglob
tool_entries=0
for entry in "${tool_pages[@]}"; do
  [[ "$entry" == "$tools" ]] && continue
  tool_entries=$((tool_entries + 1))
  name=${entry#"$site"/}
  url=/${name%index.html}
  grep -Eq '<strong>Official site:</strong> <a href="https?://[^"]+">' "$entry" \
    || fail "tool entry $name lacks its Official site link" "$tools_md"
  grep -Eq '<strong>Status:</strong> (Exploring: preliminary impressions|Evaluated: tested findings)' "$entry" \
    || fail "tool entry $name lacks a Status line (tool_status exploring or evaluated)" "$tools_md"
  grep -Eq '<strong>Last updated:</strong> [A-Z][a-z]{2} [0-9]{1,2}, [0-9]{4}' "$entry" \
    || fail "tool entry $name lacks a Last updated date (last_updated)" "$tools_md"
  grep -Fq "href=\"$url\"" "$tools" \
    || fail "Tools I Investigate index does not link the entry $url" "$tools_md"
done
if grep -Fq 'Status unknown' "$tools"; then
  fail "Tools I Investigate index lists an entry with no known status" "$tools_md"
fi
# No entry is a legitimate state (the initial list is the owner's to supply), but
# then the index must say so, and it must not say so while it has entries.
if (( tool_entries == 0 )); then
  grep -Fq 'No investigation is published here yet.' "$tools" \
    || fail "Tools I Investigate has no entry pages, and the index does not say so" "$tools_md"
  echo "Tools I Investigate: no entry pages built; checked the index's empty state"
elif grep -Fq 'No investigation is published here yet.' "$tools"; then
  fail "Tools I Investigate has $tool_entries entry pages, but the index says none is published" "$tools_md"
fi

# Shipped ’26 page: the issue's text, with its two links in the content (the layout's
# <section class="content">), and no figure beyond the issue's. The source writes ’26 with the
# right single quote, which kramdown keeps, so the text checks match it as built.
shipped="$site/docs/shipped-26/index.html"
shipped_md=docs/shipped-26.md
test -f "$shipped" || fail "Shipped ’26 page was not built at $shipped" "$shipped_md"
shipped_content=$(sed -n '/<section class="content">/,/<\/section>/p' "$shipped")
[[ -n "$shipped_content" ]] || fail "Shipped ’26 page has no content section" _layouts/docs.html
for ref in 'href="https://shipped.gtmagentcy.com/lmilbaum"' 'href="https://github.com/lmilbaum"'; do
  grep -Fq "$ref" <<<"$shipped_content" || fail "Shipped ’26 page lacks $ref in its content" "$shipped_md"
done
for text in '673 commits, 16 repos' 'Longest streak: 32 days' 'Biggest launch: Platform-Engineering' '240 of them co-written with AI'; do
  grep -Fq "$text" <<<"$shipped_content" || fail "Shipped ’26 page lacks '$text'" "$shipped_md"
done
# Each figure in the text must be on the issue's list. The text is the tags stripped, so an
# <h1> tag name is not a figure; $1 names where the figure is, for the failure message.
check_figures() {
  local where=$1 text=$2 figure
  while IFS= read -r figure; do
    case "$figure" in
      26|2026|2027|673|16|32|240) ;;
      *) fail "$where has figure $figure, which is not in the issue's text" "$shipped_md" ;;
    esac
  done < <(sed -E 's/<[^>]*>//g' <<<"$text" | grep -oE '[0-9]+' || true)
}
[[ -n "$(sed -E 's/<[^>]*>//g' <<<"$shipped_content" | grep -oE '[0-9]+' || true)" ]] \
  || fail "Shipped ’26 page has no figures to check" "$shipped_md"
check_figures "Shipped ’26 page content" "$shipped_content"
# The title element, and the two meta description tags (their content is in attributes, so
# the tags are not stripped for these).
title_line=$(grep -F '<title>' "$shipped" || true)
[[ -n "$title_line" ]] || fail "Shipped ’26 page has no title element" "$shipped_md"
check_figures "Shipped ’26 page <title>" "$title_line"
for meta in 'name="description" content="[^"]*"' 'property="og:description" content="[^"]*"'; do
  meta_text=$(grep -oE "$meta" "$shipped" || true)
  [[ -n "$meta_text" ]] || fail "Shipped ’26 page has no ${meta%% *} meta tag" "$shipped_md"
  check_figures "Shipped ’26 page ${meta%% *} meta tag" "$meta_text"
done
# The homepage's list item for the page, one line in the built homepage: its figures
# are the item's own, not the Open Source section's other items.
shipped_item=$(grep -F 'href="/docs/shipped-26/"' "$page" || true)
[[ -n "$shipped_item" ]] || fail "Shipped ’26 list item missing from the homepage's Open Source section" docs/shipped-26.md
check_figures "Homepage Open Source item for Shipped ’26 (README.md)" "$shipped_item"
if grep -Eq 'href="[^":]*\.md"' "$shipped"; then
  fail "unrewritten .md link on the Shipped ’26 page (jekyll-relative-links)" "$shipped_md"
fi

# The custom 404 page (issue #229): GitHub Pages serves the site's root 404.html, with
# HTTP 404, for every missing path, nested ones included. It uses the docs layout and
# links home. Served at /no/such/page, a relative href or src would resolve under
# /no/such/, so every one must be root-relative, a fragment or absolute; styles stay inline.
notfound="$site/404.html"
notfound_md=404.md
test -f "$notfound" || fail "404 page was not built at 404.html" "$notfound_md"
grep -Eq '<h1[^>]*>Page not found</h1>' "$notfound" \
  || fail "404 page lacks its heading (Page not found)" "$notfound_md"
grep -Fq '<a class="back-link" href="/">' "$notfound" \
  || fail "404 page is not in the docs layout (no back-link to /)" "$notfound_md"
notfound_content=$(sed -n '/<section class="content">/,/<\/section>/p' "$notfound")
grep -Eq '<a href="/">[^<]*homepage' <<<"$notfound_content" \
  || fail "404 page content lacks its link to the homepage (href=\"/\")" "$notfound_md"
# Double-quoted, single-quoted and unquoted values alike; each is rewritten double-quoted
# (a value the rewrite cannot normalise keeps its quote and fails the test below).
notfound_refs=$(grep -oiE "(href|src)=(\"[^\"]*\"|'[^']*'|[^[:space:]>\"']+)" "$notfound" \
  | sed -E "s/^([^=]*)=[\"']?([^\"']*)[\"']?\$/\1=\"\2\"/" \
  || true)
[[ -n "$notfound_refs" ]] || fail "404 page has no href or src to check" "$notfound_md"
# "//host" is protocol-relative, not root-relative, so it does not count.
bad_refs=$(grep -viE '^(href|src)="(/"|/[^/]|#|https?://)' <<<"$notfound_refs" || true)
[[ -z "$bad_refs" ]] \
  || fail "404 page has a link that breaks on a nested path: ${bad_refs//$'\n'/ }" "$notfound_md"
grep -Fq '<style>' "$notfound" || fail "404 page has no inline styles" _layouts/docs.html
if grep -Eqi '<base[[:space:]>]|<link[^>]*stylesheet' "$notfound"; then
  fail "404 page has a <base> tag or an external stylesheet" "$notfound_md"
fi

test -f "$site/favicon.ico" || fail "favicon.ico was not built"
test -f "$site/assets/images/favicon.svg" || fail "favicon.svg was not built"
test -f "$site/assets/images/apple-touch-icon.png" || fail "apple-touch-icon.png was not built"
for p in "$page" "$site/docs/edge-appliance/glossary.html" "$hackathon" "$tools" "$notfound"; do
  grep -q 'rel="icon"' "$p" || fail "favicon link missing from $p"
done

# The footer year is site.time, read when the build starts. Take the expected year
# from the build output, not the clock: the homepage's mtime is when the build
# wrote it (rendered pages are written fresh; static files keep their source
# mtime). A build that starts just before a New Year writes after it, so in the
# first five minutes of January 1 the year before passes too.
stamp=$(date -u -r "$page" '+%Y %m%d%H%M') || fail "cannot read the build time of $page"
built_year=${stamp% *}
years=" $built_year "
# MMDDHHMM up to 01010004 is Jan 1 00:00-00:04 UTC. 10# forces base 10: the leading
# zero would otherwise make the number octal.
(( 10#${stamp#* } > 1010004 )) || years+="$((built_year - 1)) "
year=$(sed -nE 's/.*<footer>&copy; ([0-9]{4}) Liora Milbaum<\/footer>.*/\1/p' "$page")
[[ -n "$year" && "$years" == *" $year "* ]] \
  || fail "footer year '${year}' is not the build year ($built_year) in index.html" _layouts/home.html
for p in "$page" "$site/docs/edge-appliance/glossary.html" "$hackathon" "$tools" "$notfound"; do
  layout=_layouts/docs.html; [[ "$p" == "$page" ]] && layout=_layouts/home.html
  grep -Fq "<footer>&copy; $year Liora Milbaum</footer>" "$p" \
    || fail "footer year is not the build year ($year) in ${p#"$site"/}" "$layout"
done

# Every og:image on every built page must be an absolute site URL to a built file.
while IFS= read -r -d '' html; do
  layout=_layouts/docs.html
  [[ "${html#"$site"/}" == index.html ]] && layout=_layouts/home.html
  total=$(grep -o 'property="og:image"' "$html" | wc -l || true)
  exact=$(grep -oE '<meta property="og:image" content="[^"]*">' "$html" | wc -l || true)
  if (( total != exact )); then
    fail "malformed og:image in ${html#"$site"/}" "$layout"
  fi
  while IFS= read -r image; do
    case "$image" in
      https://lioramilbaum.com/?*) ;;
      *) fail "og:image is not an absolute site URL in ${html#"$site"/}: '$image'" "$layout" ;;
    esac
    path=${image#https://lioramilbaum.com/}
    path=${path%%[?#]*}
    test -f "$site/$path" || fail "og:image target not built: $image" "$layout"
  done < <(grep -oE '<meta property="og:image" content="[^"]*">' "$html" | sed -E 's/.*content="([^"]*)">/\1/')
done < <(find "$site" -name '*.html' -print0)

for repo_only in CNAME scripts .claude .github AGENTS.md AGENTS.html; do
  test ! -e "$site/$repo_only" || fail "repo-only path published: $repo_only" _config.yml
done

# Skip link and shared block (AGENTS.md rule 4): every built HTML page carries the skip link
# as its first element in <body>, one <main id="main">, and the same shared CSS block as the
# other layout, from its marker comment to the end marker. The five pages named here must be
# built; every other *.html under the site is checked as well.
shared_block() { sed -n '/Shared by both layouts (AGENTS.md rule 4)/,/End of the shared block\./p' "$1"; }
# A find that cannot read part of the site fails here, not as a shorter list that passes.
listing=$(cd "$site" && find . -name '*.html' -type f) || fail "cannot list the built pages under $site; find failed"
# Google's verification file is not a page: Search Console needs exactly this one line, so the page
# checks below skip it. The sitemap check still fails if the sitemap lists it.
google_file=google9a14f9e1fffbdea8.html
[[ "$(cat "$site/$google_file" 2>/dev/null)" == "google-site-verification: $google_file" ]] \
  || fail "Google verification file is missing or changed: $google_file" "$google_file"
built=()
while IFS= read -r rel; do if [[ -n "$rel" && "$rel" != "./$google_file" ]]; then built+=("${rel#./}"); fi; done <<<"$(LC_ALL=C sort <<<"$listing")"
(( ${#built[@]} > 0 )) || fail "no built HTML pages under $site"
for need in index.html docs/edge-appliance/glossary.html docs/qodo-software-factory-hackathon/index.html docs/shipped-26/index.html docs/tools/index.html 404.html; do
  [[ " ${built[*]} " == *" $need "* ]] || fail "required page not built: $need"
done
skip_pages=()
for rel in "${built[@]}"; do skip_pages+=("$site/$rel"); done
# The reference is the homepage's block. Every other page is compared with it, so a mismatch
# is reported on the page that differs, with that page's layout.
ref_block=$(shared_block "$page")
[[ -n "$ref_block" ]] || fail "shared CSS block missing from the homepage" _layouts/home.html
for p in "${skip_pages[@]}"; do
  name=${p#"$site"/}
  layout=_layouts/docs.html; [[ "$p" == "$page" ]] && layout=_layouts/home.html
  flat=$(tr '\n' ' ' < "$p")
  grep -Eq '<body> +<a class="skip-link" href="#main">Skip to content</a>' <<<"$flat" \
    || fail "skip link is not the first element in <body> of $name" "$layout"
  # Every <main> opening tag counts, so a second landmark in the content fails too.
  mains=$(grep -oE '<main[[:space:]>]' "$p" | wc -l || true); mains=${mains//[[:space:]]/}
  (( mains == 1 )) || fail "$name has $mains <main> elements; it needs exactly one, <main id=\"main\" tabindex=\"-1\">" "$layout"
  exact=$(grep -o '<main id="main" tabindex="-1">' "$p" | wc -l || true); exact=${exact//[[:space:]]/}
  (( exact == 1 )) || fail "$name's <main> is not <main id=\"main\" tabindex=\"-1\">" "$layout"
  block=$(shared_block "$p")
  [[ -n "$block" ]] || fail "shared CSS block missing from $name" "$layout"
  grep -Fq '.skip-link' <<<"$block" && grep -Fq ':focus-visible' <<<"$block" \
    && grep -Fq 'prefers-reduced-motion: reduce' <<<"$block" \
    || fail "shared CSS block in $name lacks the skip link, focus outline or reduced motion rule" "$layout"
  [[ "$block" == "$ref_block" ]] \
    || fail "shared CSS block in $name differs from the homepage's; _layouts/home.html and _layouts/docs.html must carry the same block" "$layout"
done

# Search engines: every built page except 404.html names its own address as canonical (the
# layouts), and sitemap.xml lists exactly those addresses (jekyll-sitemap). robots.txt points to
# the sitemap and blocks nothing. The 404 page is served at any missing address, so it has neither.
sitemap="$site/sitemap.xml"
test -s "$sitemap" || fail "sitemap.xml was not built" _config.yml
expected_urls=()
for rel in "${built[@]}"; do
  layout=_layouts/docs.html; [[ "$rel" == index.html ]] && layout=_layouts/home.html
  canonicals=$(grep -oE '<link rel="canonical"[^>]*>' "$site/$rel" || true)
  if [[ "$rel" == 404.html ]]; then
    [[ -z "$canonicals" ]] || fail "404.html must not have a canonical link" "$layout"
    continue
  fi
  url="https://lioramilbaum.com/$rel"
  [[ "$url" == */index.html ]] && url=${url%index.html}
  [[ "$canonicals" == "<link rel=\"canonical\" href=\"$url\">" ]] \
    || fail "$rel needs exactly one canonical link, to $url (got: ${canonicals//$'\n'/ })" "$layout"
  expected_urls+=("$url")
done
listed=$(grep -oE '<loc>[^<]*</loc>' "$sitemap" | sed -E 's/<[^>]*>//g' | LC_ALL=C sort || true)
[[ "$listed" == "$(printf '%s\n' "${expected_urls[@]}" | LC_ALL=C sort)" ]] \
  || fail "sitemap.xml does not list exactly the built pages (got: ${listed//$'\n'/ })" _config.yml
robots="$site/robots.txt"
test -s "$robots" || fail "robots.txt was not built" _config.yml
grep -Fxq 'Sitemap: https://lioramilbaum.com/sitemap.xml' "$robots" \
  || fail "robots.txt does not name the sitemap" _config.yml
if grep -Eqi '^[[:space:]]*disallow:[[:space:]]*[^[:space:]]' "$robots"; then
  fail "robots.txt blocks part of the site" _config.yml
fi

echo "Homepage checks passed"
