# Markdown syntax supported by Observant Notes

This fixture uses the syntax accepted by the Notes parser. Keep the block markers exactly as shown when testing pasted content.

## Inline formatting

- Bold: **bold text**
- Italic: *italic text*
- Bold and italic: ***bold italic text***
- Strikethrough: ~~removed text~~
- Highlight: ==highlighted text==
- Inline code: use a single backtick pair around the code.
- Underline: <u>underlined text</u>
- Inline math: $x^2 + y^2$

## Headings and lists

# Heading 1
## Heading 2
### Heading 3

- First item
- Second item
  - Nested item

1. First numbered item
2. Second numbered item

- [ ] Incomplete task
- [x] Complete task

## GFM table

A GFM pipe table requires a delimiter row between the heading row and data rows.

| Component | Quantity | Status |
| --- | ---: | :---: |
| Solar panels | 12 | Ready |
| Batteries | 3 | Ready |

## Callouts

Every line in a callout, including the body, must begin with >.

> [!NOTE] Information
> This is a valid callout.
> It can contain more than one line.

> [!WARNING]- Collapsed warning
> This is a collapsible callout that starts closed.

> [!TIP]+ Expanded tip
> This callout starts expanded.

## Toggle

The details block must contain one summary line and a closing details tag.

<details>
<summary>More details</summary>

The body can contain Markdown paragraphs, lists and code.

- First item
- Second item

</details>

## Display mathematics

Use a pair of dollar-dollar delimiters on separate lines.

$$
\frac{a+b}{c}
$$

## Mermaid diagrams and charts

The language label is part of the opening code fence.

~~~mermaid
flowchart TD
  A[Collect] --> B[Analyze]
  B --> C[Decide]
~~~

~~~mermaid
pie showData
  "Solar" : 60
  "Wind" : 40
~~~

## Important test distinctions

- A standalone [!NOTE] is not a callout; it needs the blockquote marker.
- flowchart TD or pie without a fenced mermaid block is not a diagram.
- A list of Column and Value labels is not a GFM table without the delimiter row.
- A details block without summary and its closing tag is not a valid Observant toggle.
