---
layout: docs
title: Port
description: Tracking contributions across independent upstream repositories.
summary: I tested Port blueprints, relations and dashboard widgets against my public GitHub contributions.
tool_url: https://www.port.io/
tool_status: evaluated
last_updated: 2026-12-05
permalink: /docs/tools/port/
---

# Port

**Official site:** [Port](https://www.port.io/)

**Status:** Evaluated: tested findings

**Last updated:** {{ page.last_updated | date: "%b %-d, %Y" }}

Investigating a tool is not an endorsement.

## The problem and why I'm investigating it

I wanted to answer a simple question before starting my next contribution: which of my upstream pull requests are still open, and where have I been helping as a reviewer? My work spans Kubernetes, Renovate and other independent GitHub organizations. Port's GitHub Ocean integration follows the repositories covered by its GitHub App installation, and a contribution to someone else's repository can fall outside that boundary. I also needed to capture submitted reviews.

## The use case I explored

I used Port as a personal developer portal for upstream contributions. A scheduled GitHub Actions workflow queries the public GitHub Search API for pull requests I authored or reviewed. Historical backfill brings in earlier work, and incremental sync picks up changes. The workflow writes repository and pull request entities through the Port API. Reprocessing a PR updates the existing entity, so a retry does not count it twice. Pulumi and Python manage the blueprint definitions and dashboard configuration separately from that workflow.

## Findings

Each finding below is marked as a tested result from the hub I built on Port and tested against my public GitHub contributions.

### Strengths

- Tested result: Modeling each pull request once let me use the same records for open-work lists and monthly merge trends.
- Tested result: A relation to the upstream repository made repository-level statistics possible.
- Tested result: The dashboard I configured groups contributions by organization, charts merges by month and lists open PRs, so I can move from the overall picture to a specific PR when I want to follow up.

### Limitations and trade-offs

- Tested result: The GitHub Ocean integration follows the repositories covered by its GitHub App installation. Getting coverage across those boundaries meant owning a separate search and synchronization workflow.
- Tested result: On my OSS Pull Request blueprint, the **Repository** relation is optional and accepts one target, so several pull requests can point to the same upstream repository.

## Examples and links

- [Read the Open Source Contribution Hub case study](../port-contribution-hub.md)
- [GitHub Ocean capabilities](https://docs.port.io/context-lake/ingestion/ingest-data-into-port/native-integrations/available-integrations/git/github-ocean/capabilities/)
- [GitHub Search API](https://docs.github.com/en/rest/search/search#search-issues-and-pull-requests)
- [Pulumi Port provider](https://www.pulumi.com/registry/packages/port/)
