# P09.5 service parity fixture

This fixture keeps **bold**, *italic*, `inline code`, ~~strike~~, and [an external link](https://example.com/reference).

## Tasks and Observant callouts

- [ ] An open task
- [x] A completed task

> [!WARNING] Preserve this callout
> The callout body must survive an export/import cycle.

## GFM table

| Name | Value |
| :--- | ---: |
| Alpha | 1 |
| Beta | 2 |

## Internal references

[Internal note](observant://note/target_note)

![Embedded note](observant://note/embedded_note)

[Attachment file](observant-attachment://p09-fixture-attachment)

![Attachment image](observant-attachment://p09-fixture-attachment)

[Quran reference](observant://quran/ayah/s2%3Aa255)

[Scheduled task](observant://schedule/task/task_8)

[Reserved project reference](observant://project/project_1)

A tag #p09-parity and explicit anchor follows.

^p09-fixture-anchor

A footnote reference [^source] remains connected.

[^source]: A footnote definition retained in the source.

## Mathematics

$$
\frac{a+b}{c}
$$

## Mermaid

```mermaid
flowchart TD
  A[Source] --> B[Export]
  B --> C[Import]
```
