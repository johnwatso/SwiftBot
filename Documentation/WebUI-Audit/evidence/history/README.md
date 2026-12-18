# Execution history review

The comparisons show the previous layout on the left and the new layout on the right, with light appearance above dark. Both use the same synthetic AdminPreview data. WebKit captures use the Pacific/Auckland time zone and a fixed clock.

| Surface | Desktop | iPad landscape | iPad portrait | iPhone |
| --- | --- | --- | --- | --- |
| Rules | [1440](rules-1440.webp) | [1194](rules-1194.webp) | [834](rules-834.webp) | [390](rules-390.webp) |
| Failed run | [1440](inspector-1440.webp) | [1194](inspector-1194.webp) | [834](inspector-834.webp) | [390](inspector-390.webp) |
| Sweep history | [1440](sweep-history-1440.webp) | [1194](sweep-history-1194.webp) | [834](sweep-history-834.webp) | [390](sweep-history-390.webp) |

[All six execution states](all.webp) · [Expanded Sweep report counts](sweep-open.webp)

The component gallery shows the row in [desktop light](gallery-1440-light.webp), [desktop dark](gallery-1440-dark.webp), [phone light](gallery-390-light.webp) and [phone dark](gallery-390-dark.webp). The standard visual suite also covers the [desktop gallery](components-1440.webp), [phone gallery](components-390.webp) and the Activity page on [desktop](activity-1440.webp) and [phone](activity-390.webp).

## Findings

- The previous cooldown entry appeared in both the journal list and a separate paragraph. The new view uses the journal as its primary source.
- The first phone pass cut off the destination in a permission error. Failed outcomes now have two lines on narrow screens and expand in full. Inspector facts align in two columns.
- With a run open at 320px, a new update shifted the inspector down 40px. Reserving the heading height and using the shared refresh control kept the selected row at the same position across 17 widths from 320px to 1440px.
- The full list and the inspector use existing reads. The Overview performance check recorded 12 API reads, 30 scripts and no median growth in nodes or event listeners during repeated navigation.

## Reproduction

Run the [history capture](../../../../Tools/AdminPreview/regression/history-visual.cjs) and the standard [visual suite](../../../../Tools/AdminPreview/regression/visual.cjs) against each revision with the same fixture and capture scripts. Use a different `CAPTURES` directory for each revision. Run [compare.cjs](../../../../Tools/AdminPreview/regression/compare.cjs) with the two directories and an output folder. The [workflow tests](../../../../Tools/AdminPreview/regression/workflows.test.cjs) exercise the 100-record, legacy, empty, and refresh cases in Chromium and WebKit.
