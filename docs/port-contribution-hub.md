---
layout: docs
title: Open Source Contribution Hub
description: How I use Port to track the pull requests I author and review across upstream projects.
permalink: /docs/port-contribution-hub/
image: /assets/images/port-dashboard.jpg
---

# Open Source Contribution Hub

I wanted to answer a simple question before starting my next contribution. Which of my upstream PRs are still open, and where have I been helping as a reviewer? My work spans Kubernetes, Renovate and other independent GitHub organizations. Port's GitHub Ocean integration follows the repositories covered by its GitHub App installation. A contribution to someone else's repository can fall outside that boundary, and I also needed to capture submitted reviews.

## From GitHub activity to Port entities

A scheduled GitHub Actions workflow queries the public GitHub Search API for PRs I authored or reviewed. Historical backfill brings in earlier work. Incremental sync picks up changes, applies configurable exclusions and writes repository and PR entities through the Port API. Reprocessing a PR updates the existing entity, so a retry does not count it twice. Unit tests, secret scanning and Renovate support the ingestion code.

![GitHub Search results flow through scheduled GitHub Actions to the Port API. Each OSS Pull Request can link to one OSS Repository. Pulumi manages the catalog schema and dashboard.](/assets/images/port-architecture.png)

The **Repository** relation on **OSS Pull Request** points to **OSS Repository**. It is optional and accepts one target, so several pull requests can point to the same upstream repository. That relation lets me aggregate contributions by repository. Pulumi and Python manage the blueprint definitions and dashboard configuration separately from the workflow that refreshes the data.

## What the dashboard shows

![Port dashboard showing 412 authored, 312 merged, 47 open and 32 reviews on December 5, 2026.](/assets/images/port-dashboard.jpg)

On December 5, 2026, the four dashboard cards read **412 authored**, **312 merged**, **47 open** and **32 reviews**. These are separate views of activity. An authored PR can also be merged. Below the counters, the dashboard groups contributions by organization, charts merges by month and lists open PRs. I can move from the overall picture to a specific PR when I want to follow up.

## Where I want to take it

My next goal is a contribution inbox that uses CI and review state to surface PRs that need my attention. I also want to explore impact metrics, a project and community portfolio, automated follow-ups and contribution reports. A catalog of real PRs and repositories would give future AI-assisted discovery, PR analysis and validation a concrete starting point in my personal software factory.

Thank you to Yarden Rokach for introducing me to Port and to Oladipupo Ibeun for the detailed guidance that helped me build the hub.

[GitHub Ocean capabilities](https://docs.port.io/context-lake/ingestion/ingest-data-into-port/native-integrations/available-integrations/git/github-ocean/capabilities/) · [GitHub Search API](https://docs.github.com/en/rest/search/search#search-issues-and-pull-requests) · [Pulumi Port provider](https://www.pulumi.com/registry/packages/port/)
