# Phase 4.2.1 — Link Resolution Test Matrix

| Area | Case | Expected outcome | Automated coverage |
|---|---|---|---|
| External URI | HTTP / HTTPS with a host | Accepted as an external target | Yes |
| External URI | Mailto | Accepted under the existing app policy | Yes |
| External URI | Credentials in authority | Rejected | Yes |
| External URI | Hostless HTTP(S), file, JavaScript, or other schemes | Rejected | Yes |
| Internal note | Existing active note and active category | Resolved to a page ID | Resolver implementation |
| Internal note | Missing, archived, deleted, or unavailable category | Unresolved; source unchanged | Resolver implementation |
| Wiki link | One exact active title/alias match | Resolved to a page ID | Repository implementation |
| Wiki link | No exact match | Unresolved | Repository implementation |
| Wiki link | Multiple exact matches | Ambiguous; never choose arbitrarily | Repository implementation |
| Heading | Existing local heading slug | Resolved in the current AST | Yes |
| Heading | Duplicate heading | Deterministic -1, -2 suffix | Yes |
| Heading | Missing heading | Unresolved | Resolver implementation |
| Block anchor | Matching explicit ^id definition | Resolved separately from headings | Yes |
| Block anchor | Missing definition | Unresolved | Resolver implementation |
| App-owned refs | Quran, dhikr, schedule | Preserve typed target ID for existing navigation adapter validation | Parser + resolver |
| Deferred refs | Attachment, project, tag | Keep attachment delegated; reserved/inert refs do not launch | Resolver implementation |

The automated tests exercise pure URI policy and current-document heading/block
resolution. Database-backed page/wiki cases remain candidates for repository
integration tests. Package 2.2 owns wiring these resolved targets to the live
renderer callback and the existing NoteLinkNavigation route adapter.
