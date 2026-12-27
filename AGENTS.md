# lioramilbaum.com — Agent Guide

Personal portfolio site for Liora Milbaum, hosted at [lioramilbaum.com](https://lioramilbaum.com) via GitHub Pages. Built with plain Jekyll using the `jekyll-build-pages` action (see `.github/workflows/check-site.yml` for the pinned version).

- `README.md` is the homepage (`permalink: /`, `layout: home`).
- `docs/edge-appliance/glossary.md` is the living reference for the Edge Appliance architecture article series.
- Deploys happen automatically when `main` changes on `lioramilbaum/lioramilbaum.github.io`.
- PRs go from the `lmilbaum` fork to `lioramilbaum/lioramilbaum.github.io`.

## Setup

Clone the fork, add upstream, bring main up to upstream's (a merge upstream does not sync the fork's main), and run every command in this guide from the repo root:

```bash
git clone https://github.com/lmilbaum/lioramilbaum.github.io.git
cd lioramilbaum.github.io
git remote add upstream https://github.com/lioramilbaum/lioramilbaum.github.io.git
git fetch upstream
git merge --ff-only upstream/main
```

Every script that uses Docker needs the Docker daemon running. Each image is pulled on its first use (the Jekyll build image is about 0.7 GB, the Playwright image about 2.6 GB), which needs network once; the "no network" notes below hold after that. `scripts/test-agent.sh` needs `jq`. `scripts/snapshot-site.sh` first deletes every `*.png` in its output directory, `scripts/check-links.sh` can hit GitHub's unauthenticated request limit (`GITHUB_TOKEN` raises it), and the Verify preview server holds its terminal until Ctrl-C.

The site build (`scripts/build-site.sh`) requires Docker only. No GitHub token or network access is needed for it: the build runs with `--network none`, and `_config.yml` pins `url` and `baseurl` so jekyll-github-metadata never calls the GitHub API. The build image is amd64-only (it runs under emulation on Apple Silicon). Screenshots (`scripts/snapshot-site.sh`) are the exception: they need Docker and network access. `scripts/check-workflows.sh` needs Docker only (`--network none`). `scripts/check-browser.sh` needs Docker and network (`npm ci` installs Playwright in the container from `scripts/check-browser/package-lock.json`, which pins the npm tarballs by integrity; its version must match the image's). It serves the site inside the container, so unlike the screenshot step it also works on native Linux Docker. `scripts/check-links.sh` needs network. `scripts/test-story.sh` needs `uv`; its one network step is `uv sync`, which installs the Python in `scripts/story-tests/.python-version` and coverage.py from `uv.lock` (hash-checked). `mise.toml` pins the `uv` version: `mise install` installs it (without mise activated, run the script as `mise exec -- bash scripts/test-story.sh`), and CI does the same with `jdx/mise-action`. Renovate moves the action pin, the mise version in `check-site.yml` and that `uv` version (all in the GitHub Actions group: minor, patch and digest updates automerge, and a major update waits for the owner), the Python in `.python-version`, and coverage.py in `scripts/story-tests/pyproject.toml` and `uv.lock`; `renovate.json` has no automerge rule for those last two, so the owner merges them. The screenshot step is verified on Docker Desktop (macOS). On native Linux Docker, the standalone preview (`scripts/snapshot-site.sh` against a server bound to 127.0.0.1) is not reachable through host-gateway, and that path is not supported.

The agent run (`.github/workflows/agent-run.yml` and `scripts/agent-run.sh`) takes an issue the owner labels `ready-for-agent`, makes the change on a `fix/issue-N` or `feat/issue-N` branch in the owner's fork, opens the PR, assigned to the owner, with the issue's acceptance criteria, and waits for CI on the PR head. The runner needs `jq`, `gh`, `git` and a running Docker daemon, and stops before any step if one is missing. The model is Claude Code, pinned in `scripts/agent/package-lock.json`; the workflow's `npm ci` installs its Linux build, under Node 24 (`node-version` in `agent-run.yml`, which the claude-code engines need at 22 or later). Renovate moves `node-version` as it moves a `uses:` pin (it extracts the value from `actions/setup-node`, so it is in the GitHub Actions group: minor, patch and digest updates automerge, and a major update waits for the owner). `scripts/check-workflows.sh` requires it to be an explicit integer major version of 22 or later, so `lts/*`, a range and a full version fail the check. The check also pins the job's `if:` as one exact string (the owner's five `&&` terms, in order) and its steps as an exact ordered list (checkout, setup-node, the jq install, `npm ci --prefix scripts/agent` and the agent run), each with its exact keys, so a step that is added or moved, or that has a key the list lacks, fails the check. The job's timeout is 180 minutes, for the checks, the model's calls and the wait for CI on the PR head (up to 20 minutes). Three Actions secrets are needed: `CLAUDE_CODE_OAUTH_TOKEN` (the model), `AGENT_FORK_TOKEN` (a fine-grained token on `lmilbaum/lioramilbaum.github.io` with contents read and write and workflows read and write, which pushes the branch; it keeps the Workflows permission because GitHub refuses a token push that adds or changes `.github/workflows/` files without it (#106)) and `AGENT_PR_TOKEN` (a fine-grained token on `lioramilbaum/lioramilbaum.github.io` with pull requests read and write, issues read and write, contents read, and commit statuses read, which opens the PR, sets the labels and reads the PR head's CI). Fine-grained tokens have no Checks permission (GitHub offers it only to GitHub Apps), so the runner reads the PR head's check runs because the repo is public; if that read returns nothing, the run stops `agent-stuck` at the `ci` stage (none reported) and never labels the PR `agent-done`. The agent run never syncs the fork's `main`, and no workflow does. Because `AGENT_FORK_TOKEN` has the Workflows permission, a push by the agent run could write workflow files on the fork; the barriers against that are the model's `.github` Edit deny and the runner's guard on `.github/` changes, not the token (residual risk 9).

What is enforced:

- **Trigger.** The workflow runs only for the owner's `ready-for-agent` label on the owner's own issue, never on a pull request, and it runs main's copy of the runner and scripts. The three secrets are set on the one step that runs the runner, and `scripts/check-workflows.sh` fails if `secrets.` appears anywhere else in the file.
- **Tokens.** The three tokens are in the runner's process environment only, which runs git and gh. The runner replaces exact matches of the three values with `[redacted]` in every text it posts or logs (stop comments, the PR body, the Actions log), and it refuses a commit whose diff contains one.
- **The model's environment.** Claude Code runs with `env -i`: `PATH`, a throwaway `HOME` (a fresh directory in the run's work directory, not the runner's `HOME`) and `CLAUDE_CODE_OAUTH_TOKEN`, nothing else.
- **The model's tools.** Claude Code runs with `--restricted`: no Bash and no WebFetch, the project and user settings ignored, and the file tools confined to the clone and the run's output directory. `--tools` and `--allowedTools` name Read, Edit, Write, Glob and Grep, and `--disallowedTools` denies Read of `/proc`, `/etc`, the runner's private directory and its own dotfiles (`.config`, `.docker`, `.ssh` and `.gitconfig` under its home directory), and Edit of `.git`, `.claude`, `.mcp.json`, `.github`, `CNAME`, `scripts/agent-run.sh`, `scripts/agent/` and `scripts/build-site.sh`. A Read deny blocks every file under its path and overrides `--add-dir`, so the runner stops before the model if the clone or the run's output directory lies under one of those Read paths. `--permission-prompts none` denies anything that would prompt. Claude Code checks these rules when it starts: its Read rules cover Glob and Grep, and its Edit rules cover Write.
- **The runner's private directory.** A 0700 directory in the run's work directory, outside the file tools' reach, holds the askpass script (which gives git the fork token), the prompt, a copy of Claude Code, and a checkout of main that supplies the scripts the runner runs: `build-site.sh`, `check-site.sh` and `snapshot-site.sh`. The runner checks the checksums of the askpass script, the prompt, every file under main's `scripts/` (recursively, so a file added, removed or renamed there changes them too), and `.git/config`, before each use, and stops if one changed.
- **Git.** Every git command runs with no global or system config (`GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`), with hooks and fsmonitor off. `gh` runs from the work directory, which is not a repository.
- **Guards.** The runner refuses to call the model, or to commit, when the change touches a guarded path (`.github/`, `.claude/`, `.mcp.json`, the runner, `scripts/agent/`, `scripts/build-site.sh`, `CNAME`). A rename or move out of a guarded path counts as touching it.
- **Checks.** Main's `scripts/build-site.sh` builds the clone in a container with `--network none`. Then two copies of `scripts/check-site.sh` check the built `_site`, each in its own container with `--network none`, no environment, and the clone mounted read-only at `/clone`: the clone's copy, which the model may change, and main's copy, mounted read-only from the private directory. Both must pass, and the log names the copy that fails.
- **CI on the head.** After it opens the PR, the run waits for the PR head's checks, as `gh pr checks` reports them. A check that failed or was cancelled stops the run at the `ci` stage, naming it. The run stops too if a check is still running after 20 minutes, or none is reported.
- **Backstop.** The token scopes limit the damage: the fork token writes only to the fork, its workflow files included, and the PR token writes only issues and pull requests upstream.

The residual risks are not closed:

1. Claude Code's permission rules are the barrier between the model and the runner's process environment, not an OS boundary, and the runner adds no sandbox beyond them. How a rule matches a path (symlinks and path spelling included) is Claude Code's, and the runner cannot check it per call. The version is pinned and the rules are validated when it starts.
2. The model holds its OAuth token and has network access for the API. A model that read the token and sent it out would leak it. The token is refused in a commit and redacted from posted text, but nothing stops the network call.
3. The build writes the clone read-write, and the model writes it too. A guarded path changed by either is caught before the next model call and before the commit, not prevented.
4. The change itself is written by the model. CI checks it, the owner reviews it, and the owner merges.
5. No model call runs in CI, so the permission rules' run-time behaviour is not tested. CI tests their exact text, the runner's refusal of changes, and the checksum and redaction paths; the first real run is the check on the rules.
6. `.github/` is guarded, so the agent cannot change a workflow. A ticket that needs workflow wiring, including the CI wiring that rule 8 requires for a new test in `check-site.yml`, cannot be finished by the run: the change is refused and the run ends `agent-stuck`, and the owner makes that change.
7. Redaction replaces exact matches of the three values. A model that writes its token encoded (base64, or split across lines) is not redacted, and the commit's token scan has the same limit. The second residual risk is the backstop for that.
8. The model may edit the clone's `scripts/check-site.sh`, and main's copy runs on the same built site, so a clone copy rewritten to pass does not pass a change that main's copy rejects. The cost: a ticket that legitimately changes an existing assertion fails main's copy, and the run ends `agent-stuck` at the checks stage for the owner to make that change. A new assertion a ticket adds is checked by the clone's copy only, until it is on main, so the model could weaken it there; the owner's review is the check for that.
9. The fork token has the Workflows permission (Setup), so the agent run's push can carry a workflow file that runs in the fork's Actions on the push itself, before any PR exists. The reach is limited to the fork: that run gets the fork's own Actions secrets and `GITHUB_TOKEN`, and the token writes only to the fork. The barriers are the runner's `.github/` guard and the model's `.github` Edit deny, not the token. The owner's review of the PR comes after the push and covers only the merge upstream. Named here as a residual risk, not closed.

The four labels must exist in the repo: `ready-for-agent` starts a run, and the run removes it when it starts and when it stops; `agent-working` marks a run in progress; `agent-stuck` marks a run that stopped, and its comment names the stage; `agent-done` marks a PR that is ready for the owner: every check on the head has passed or been skipped. When an issue closes, the Agent labels workflow (`.github/workflows/agent-labels.yml`, which runs `scripts/agent-labels.sh` with `GITHUB_TOKEN` and `issues: write` only) removes the four labels it carries, and leaves its other labels. A run that stops or finishes after its issue closed does not add `agent-stuck` or `agent-done`; a close in the moment between the runner's check and its label write can still leave the label, and the owner removes it by hand. A run whose CI check failed stops as `agent-stuck` at the `ci` stage, naming the check. A run never merges and never adds `ready-for-agent`.

Runs queue on the `agent-run` concurrency group, one at a time, and GitHub keeps only the newest pending run (cancel-in-progress is false, so the active run is not cancelled). Labelling several issues while a run is active therefore silently drops the older pending runs. A dropped run never started, so its issue keeps `ready-for-agent` and nothing posts that it was dropped. Relabel the issue (remove and re-add `ready-for-agent`) to retry.

## Verify

```bash
# Build the site locally using the same image CI uses
scripts/build-site.sh

# Run the same checks CI runs
bash scripts/check-site.sh _site

# Test the homepage's LinkedIn followers line against _data/linkedin.yml variants (Docker, no network)
bash scripts/test-site.sh

# Preview at http://localhost:4000 (absolute URLs such as og:image point at production — expected). It holds this terminal until Ctrl-C; run the next commands in another
python3 -m http.server --bind 127.0.0.1 --directory _site 4000

# Screenshot the live site into _snapshots/desktop.png (Docker and network needed). It first deletes every *.png in its output directory. Optional arguments: a base URL (default: the live site) and an output directory (default: _snapshots)
scripts/snapshot-site.sh

# Screenshot the local preview from the Preview step above into _snapshots/preview/ (Docker and network needed; Docker Desktop only, Setup)
scripts/snapshot-site.sh http://host.docker.internal:4000 _snapshots/preview

# Check that the hackathon page's external links resolve (network needed; run scripts/build-site.sh first). CI runs this too, as a non-blocking step: a dead link warns. Each run makes about 20 GitHub API requests, of the 60 an hour GitHub allows without a token, so repeat runs get 403s; to raise the limit, run it as `GITHUB_TOKEN=$(gh auth token) bash scripts/check-links.sh` (the token is sent to api.github.com only)
bash scripts/check-links.sh

# The same link check for the Shipped '26 page's links (network needed; run scripts/build-site.sh first)
bash scripts/check-links.sh _site/docs/shipped-26/index.html

# Parse the workflow files, check the yearly deploy schedule, and check that no workflow requests statuses: write or runs on pull_request_target, agent-run.yml's pins, agent-labels.yml's pins and deploy-pages.yml's guard, permissions and checkout (Docker, no network)
scripts/check-workflows.sh

# Browser checks: the hackathon page's JavaScript-off, share-link and contrast checks; on every page, the skip link, focus outline (light and dark), 320 px and 200% zoom reflow, and reduced motion; the homepage screenshot unchanged by the skip link (Docker and network; build first)
scripts/check-browser.sh

# Offline tests for scripts/story.py under a 100% coverage gate (needs uv; its one network step is uv sync, Setup)
bash scripts/test-story.sh

# Offline tests for the agent runner, the agent labels script and build-site.sh's directory argument (needs jq; no Docker, no network: stubs stand in for docker, gh, claude and the checks)
bash scripts/test-agent.sh

# Docker test: the snapshot script rejects a page that only the browser sees as 404 (Docker, network, python3 and curl)
bash scripts/test-snapshot-site.sh
```

## Rules

### 1. The glossary is tool-agnostic and follows the articles

**Where:** `docs/edge-appliance/glossary.md`

Do not use product, vendor, or tool names (no OCM, Helm, Zarf, or similar). Add a term only once a published article uses it; remove terms that articles drop. This glossary defines an implementation-agnostic architecture.

*Why:* OCM-specific terms were reverted (3dfb73d) and unpublished terms were pruned (da95e5f) to keep the glossary aligned with the published series.

### 2. Glossary headings are public permalinks

**Where:** every `##` in `docs/edge-appliance/glossary.md`

One term per `##`. Never rename or delete a heading without the owner's explicit approval.

*Why:* kramdown derives anchor IDs from heading text (`## Software Bill of Materials (SBOM)` → `#software-bill-of-materials-sbom`). Articles deep-link to these anchors; a rename silently breaks inbound links.

### 3. The homepage structure is a CI contract

**Where:** `README.md` and `scripts/check-site.sh`

Keep the four `##` topic sections with exactly these names: **Platform Engineering**, **DevOps**, **AI**, **Open Source**. Above them, as the first section, is `## News`: a list tagged `{: .news}`, newest first, of at most 5 entries (CI fails on a sixth). Each entry is a date and publisher line (`Nov 10, 2026 · Advantech`, or the date alone when there is no external publisher), a blank line, the linked title as its own paragraph, and optionally a blank line and a one-line summary; `_layouts/home.html` styles the first line as the muted date line. Above `## News` is the positioning: one identity, not a list of roles. The front matter's `description` (the tagline) holds no `|`, and the bold line **Practical platforms. Open collaboration.** comes before News. Between News and **Platform Engineering** come `## Featured work` and then `## Let's work together`. Featured work is a `{: .news}` list of four items (the edge-AI article, projectmesh, the software-factory experiment and the Open Source Contribution Hub). Each has a label line (`Article · Published Nov 10, 2026`, or `· Ongoing` for work in progress), the linked title, then **Problem:**, **My contribution:** and **Outcome:** (or **Outcome so far:**) paragraphs. State only results you can link to. Let's work together gives **Employers:**, **Clients:** and **Collaborators:** each a link to an existing destination: the LinkedIn and GitHub profiles in the layout's social links, and this repo's issues. Never add contact details that aren't already published. Under the social links is one line, `N LinkedIn followers · as of <date>`, from `_data/linkedin.yml`, which the owner updates by hand or with the `update-linkedin-followers` skill (`.claude/skills/update-linkedin-followers/SKILL.md`), given the count (it sets the date to the day of the update); it is hidden when that data is invalid, and `check-site.sh` and `scripts/test-site.sh` assert both. No section is a placeholder: CI fails on `Coming soon` and on a topic section with no link. Link internal pages with relative `.md` paths (jekyll-relative-links rewrites them); a raw `.md` href fails CI. Every new homepage link needs a matching assertion in `check-site.sh` in the same PR.

*Why:* The homepage structure is asserted on every PR. Changing a section name or adding an unasserted link breaks CI. Issue #86 replaced a broad list of roles and two `Coming soon` sections with one identity, the featured work and a next step for each audience.

### 4. Stay GitHub Pages-native; publish nothing by accident

**Where:** `_config.yml`, `_layouts/`, the repo root

- No Gemfile, theme gem, non-allowlisted plugins, JS frameworks, CDN fonts, or external CSS. Styles stay inline in the layouts.
- The homepage's fonts (Unbounded, Inter Tight and JetBrains Mono) are self-hosted in `assets/fonts/`, each with its SIL Open Font License file. The docs pages use system fonts.
- The homepage's background and entry motion are CSS only and follow the scroll position, never a timer: `scripts/check-browser.sh` compares two screenshots and rejects `<script>`. Keep background colours close in lightness to the page colour, so text on them keeps 4.5:1.
- Changes to shared elements (favicon links, dark-mode palette `#1a1a1a` / `#e0e0e0` / `#58a6ff`, footer) must be applied to both `_layouts/home.html` and `_layouts/docs.html` in the same PR.
- Every repo-only file (scripts, config, CI files) must be listed in `_config.yml`'s `exclude:` block.

*Why:* Any file at the repo root is published to lioramilbaum.com unless excluded. Overriding `exclude:` also drops Jekyll's built-in default excludes — see the comment in `_config.yml`.

### 5. Pin everything; let Renovate move the pins

**Where:** `.github/workflows/*.yml`, `renovate.json`

Every `uses:` must be a 40-character SHA with a `# vX.Y.Z` comment. `scripts/build-site.sh` parses that comment to find the image tag — keep its format (`# vX.Y.Z`). The Playwright image in `scripts/snapshot-site.sh` is tracked by the regex in `renovate.json`; keep its `image="…:vX.Y.Z-noble@sha256:…"` form. `scripts/check-browser.sh` reads the image from that line; never copy the pin. `scripts/check-browser/package.json` and its `package-lock.json` pin Playwright's npm package to the same version as that image; the lockfile pins the tarballs by integrity. Renovate moves the image and the npm package together in one PR (the `Playwright` group), and `scripts/check-browser.sh` fails if the versions differ. If a Renovate PR fails check-browser.sh's version check, one side (the image or the npm package) isn't published yet; the next run picks it up. `scripts/snapshot-site.sh` still installs its package by version only. Runners must be `ubuntu-26.04`, never `-latest`. Permissions stay least-privilege. No workflow may request `statuses: write` or use `pull_request_target`. `scripts/check-workflows.sh` asserts this, and pins `agent-run.yml`'s trigger, guard (exactly the owner's `&&` terms, in order), step list (exactly the five steps, in order, with their keys and run text), permissions, timeout, Node version (an integer major of 22 or later) and the place of its secrets (Setup). It pins `agent-labels.yml`'s trigger, guard, permissions, runner, timeout and two steps the same way. It pins `deploy-pages.yml`'s guard (both jobs run only in `lioramilbaum/lioramilbaum.github.io`, so a fork never deploys) and its permissions: `contents: read` at the workflow level, `contents: read` and `pages: read` on `package`, exactly `pages: write` and `id-token: write` on `deploy`, and `persist-credentials: false` on `package`'s checkout. Do not bump pins by hand; Renovate groups and automerges them after CI passes.

*Why:* A site about supply-chain integrity should practice what it describes. Pinning by SHA prevents silent tag moves.

### 6. A PR description follows the template

**Where:** the PR description, `.github/pull_request_template.md`

A PR description follows `.github/pull_request_template.md`, with the sections rules 8 and 10 ask for. Nothing copies it anywhere.

Until #262 this rule was about delivery docs. During the Qodo Software Factory hackathon (until 2026-12-02 23:00 UTC), each merged PR got a generated doc in `deliveries/`. That folder, and the code that made and checked the docs, were deleted. The docs stay in git history, and the hackathon page links to [the folder at a fixed commit](https://github.com/lioramilbaum/lioramilbaum.github.io/tree/00bd7e8fa7f51d901d8b1535a591a5ac1b2bf7cd/deliveries).

*Why:* no doc is generated from a PR any more, so its description is the written record of the change.

### 7. The screenshots branch is frozen

**Where:** the `screenshots` branch

There are no post-merge snapshots. Never delete, modify or push to the `screenshots` branch. `scripts/snapshot-site.sh` (Playwright in a digest-pinned Docker image) takes screenshots on demand (Verify).

*Why:* The raw URL of the November 4 baseline (`2026-11-04/desktop.png`) is embedded publicly, so moving or overwriting that branch breaks it.

### 8. Every line a PR adds or changes is tested in CI

**Where:** the code a PR adds or changes (`scripts/` except `check-*.sh`, `test-*.sh` and `story-tests/`, `.github/workflows/`, `_layouts/`, `_config.yml`) and the `## Not in this PR` section of the PR description

CI must exercise every line of code the PR adds or changes. Code already on `main` is covered when a PR changes it, not before. Test code is exempt: checks and tests (`scripts/check-*.sh`, `scripts/test-*.sh` and the `check-site.yml` steps that run them, and the Python tests, fixtures, stub executables and uv project files in `scripts/story-tests/`; other workflow changes are other code) must run in CI, but don't need tests of their own; a new check must still be run by CI against a failing input at least once (push a deliberately broken revision, let CI go red, and link that run in the PR description). Every other file under `scripts/` (`build-site.sh`, `snapshot-site.sh`, `agent-run.sh` and `agent-labels.sh`, which `scripts/test-agent.sh` tests, and `story.py`, which `scripts/test-story.sh` tests) is other code and needs tests. For `_layouts/` and `_config.yml`, a `check-site.sh` assertion on the built `_site` output that fails without the change counts as exercising it.

- Every new branch or failure path in other code has a CI test that fails without it: a case in a `scripts/test-*.sh` run by `.github/workflows/check-site.yml`, or an assertion in `scripts/check-site.sh`. Wire each new test into CI in the same PR.
- Nothing is verified only by hand. One-off mutation runs on a local machine, scripts documented as "run by hand", and manual browser checks don't count as tests. The red CI run a new check needs (above) is a CI run, not a by-hand check.
- Anything that truly can't run in CI is named in the PR's `## Not in this PR` section, with the reason (for example, LinkedIn's share dialog needs a signed-in account).

*Why:* PR #34 (issue #27) first relied on one-off mutation runs, a by-hand link check and a manual browser check, so the owner required CI coverage for every line. The rule covers only new and changed lines, so code already on `main` whose real-world behaviour CI can't reproduce, such as the real GitHub responses behind `scripts/agent-run.sh`'s `gh` calls, doesn't break it. Test code is exempt so that tests don't need tests of their own; running in CI is what keeps it honest.

### 9. A PR merges when CI has passed on its head and the owner has reviewed it

**Where:** every PR to `main`, and its checks (`.github/workflows/check-site.yml`)

A PR is ready to merge when Check site's `build` job has passed on its head. The owner then reviews it and merges it. The agent never merges, and never reports a PR as ready while a check on its head is failing, cancelled, still running or not reported.

Nothing enforces this in GitHub: no ruleset or branch protection on main requires a check or a review. The owner is the merge gate. Renovate PRs are exempt from the owner's review: they automerge after CI passes (rule 5).

*Why:* Until #265 this rule was about Qodo, an AI reviewer: every Qodo finding had to be fixed or dismissed before a merge. Its trial ended and its reviews were paused (#248), and on 2026-12-19 the owner decided to stop using it. CI and the owner's review are what is left to decide a merge.

### 10. Every issue has acceptance criteria before work starts; its PR carries them

**Where:** issues on `lioramilbaum/lioramilbaum.github.io`, `.github/ISSUE_TEMPLATE/change.md`, the `## Acceptance criteria` section of the PR description

- No work starts on an issue (no plan, branch or code) until the issue has an `## Acceptance criteria` section: a checklist in which every item is checkable, an observable result or a test that passes or fails.
- An agent picking up an issue reads it first (`gh issue view N -R lioramilbaum/lioramilbaum.github.io`). If it has no such section, or a criterion can't be checked, the agent may propose draft criteria, but it waits until the owner approves them and they are in the issue. It never treats its own draft as approved. A list under another heading (such as `## Done when`) counts once the owner renames it.
- The PR that closes the issue copies the checklist, and only the checklist, into an `## Acceptance criteria` section right after `Closes #N` (the template has none; add it), so the reviewer sees the request beside the change. A PR that works on the issue without closing it writes `Refs #N` in place of `Closes #N`, and the section goes right after that line. A PR with no linked issue writes `No linked issue.` in place of the `Closes #` line, as the template says.
- Renovate's Dependency Dashboard and Renovate PRs are exempt. CI does not check this.

*Why:* The Qodo Software Factory hackathon's Day 3 challenge asks every PR description to carry the ticket link and its acceptance criteria. PRs #25 (issue #24) and #34 (issue #27) linked their issues but not the criteria; Qodo found its requirement gaps only by reading the linked issues.

### 11. A check that cannot read its input fails; it never passes

**Where:** code that decides whether a change passes, fails or is ready, or that records evidence: `scripts/check-*.sh`, `scripts/snapshot-site.sh`, `scripts/agent-run.sh`, `scripts/story.py`, the workflow steps that run them, and the failure cases in `scripts/test-*.sh`. Like rule 8, it applies to the code a PR adds or changes.

- An input the code cannot read is a failure, an error or an explicit `unknown`, never a pass, a zero or a clean result. That covers a file that is missing, a command or API call that fails or times out, a response in a layout the code does not recognise, and a list that comes back empty when it should not (no checks reported on the head, no findings parsed from a review that does not say it is clear).
- Code that skips a check at run time (nothing it covers changed) prints that it skipped, and why.
- An advisory step does not block the merge, but it never passes silently: it fails or warns, naming what it could not read. `scripts/check-links.sh` exits non-zero and names what failed (as a `::warning::` in CI), and CI runs it as a non-blocking step.
- A test of a failure path checks why the command failed (its message or exit code), not only that it failed, so an unrelated failure, such as a missing tool or a network error, cannot pass it.
- An exemption these rules name is a decision, not an unread input: Renovate PRs (rule 9).
- Rule 8 requires a test for each new failure path; this rule says what the path does.

*Why:* Qodo raised the same finding, in different code, on five of the six PRs whose review history was mined for the hackathon's Day 5 challenge (#25, #34, #45, #46, #54 and #60): a check that passed because it could not read its input, or skipped without saying so. "Snapshot errors pass the 404 test" (#25), "Broken submission links pass link checks" and "Manual reruns can silently skip the browser check" (#34), "An unread Qodo layout counts as zero open findings" (#46), "Agent-ready PRs can have failing CI" (#54) and "Unusual doc names skip validation" (#60) were each fixed the same way: fail, or report `unknown`. The old rules 6 (on delivery docs) and 9 (on Qodo findings) recorded those fixes case by case. Mining that review history (#53) found the pattern behind them.

## Workflow

Before starting an issue, read it and confirm it has acceptance criteria (rule 10).

Conventional commit prefixes: `feat`, `fix`, `docs`, `chore`, `ci`. One commit per PR.

A PR is ready to merge when CI has passed on its head. The owner reviews it and merges it (rule 9).
