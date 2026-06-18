# ReportPortal Sprinklr custom fork

Backup and deployment hub for Sprinklr-specific ReportPortal customizations on top of official **5.15.x** / **develop** upstream.

## Two-branch strategy

| Branch | Where | Purpose |
|--------|-------|---------|
| **`sprinklr-custom-upstream`** | Each fork below | Rebased on official `develop` (or `master` for kubernetes). Used for **upstream PRs** to `reportportal/*`. Universal changes only. |
| **`sprinklr-custom`** | Each fork below | Full custom line (5.15.x base + all Sprinklr features). **Includes project-specific code** not submitted upstream. |

### Sprinklr-only (kept on `sprinklr-custom`, removed from upstream MRs)

- Jira **fixVersions** in ticket tooltip, `Ticket` DTO, plugin `getIssue`, Post Issue version-ID payload
- Jira severity field `customfield_22858` (CARE) — also Sprinklr-specific; may remain in upstream MRs until made configurable
- QA6 / hybrid-host build wiring, custom Docker tags, internal scripts

## Service forks (full code on `sprinklr-custom`)

| Component | Fork | Upstream PR |
|-----------|------|-------------|
| commons | https://github.com/iamansaxena/commons | https://github.com/reportportal/commons/pull/87 |
| commons-dao | https://github.com/iamansaxena/commons-dao | https://github.com/reportportal/commons-dao/pull/1219 |
| service-api | https://github.com/iamansaxena/service-api | https://github.com/reportportal/service-api/pull/2721 |
| service-ui | https://github.com/iamansaxena/service-ui | https://github.com/reportportal/service-ui/pull/5461 |
| plugin-bts-jira-cloud | https://github.com/iamansaxena/plugin-bts-jira-cloud | https://github.com/reportportal/plugin-bts-jira-cloud/pull/127 |
| migrations | https://github.com/iamansaxena/migrations | https://github.com/reportportal/migrations/pull/443 |
| kubernetes (helm) | https://github.com/iamansaxena/kubernetes | https://github.com/reportportal/kubernetes/pull/543 |

## Documentation in this repo

- [`docs/UPSTREAM_MR_CHANGELOG.md`](docs/UPSTREAM_MR_CHANGELOG.md) — cross-repo change log for official MRs
- [`docs/FEATURES_AND_IMPROVEMENTS.md`](docs/FEATURES_AND_IMPROVEMENTS.md) — full feature catalog (includes Sprinklr-only items)
- [`docs/CUSTOM_BUILD_AND_DEPLOY.md`](docs/CUSTOM_BUILD_AND_DEPLOY.md) — build and deploy custom images
- [`scripts/`](scripts/) — build, push, plugin reload helpers

## Suggested merge order (upstream)

```
commons → commons-dao → migrations → service-api → service-ui → plugin-bts-jira-cloud → kubernetes
```

## Production images (Sprinklr)

Docker Hub: `iamansaxena/reportportal-custom-sprinklr` — tags documented in `docs/CUSTOM_BUILD_AND_DEPLOY.md`.
