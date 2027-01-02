# Design system

This is how Code Station looks and behaves, and the parts it is built from. Use it when you build or change anything a person can see.

The code lives in `Sources/MenuBarApp/DesignSystem`. This page says what is there and when to use it. The code is the source of truth for exact values.

## The three rules

1. **Pick a step, not a number.** Sizes, gaps, corners, colours and timings come from the named steps below. A raw number in a feature view is a sign that something is off.
2. **Use the shared part.** If a button, row, card or dialog already exists, use it. Do not draw a look-alike by hand.
3. **Grow the system, not the screen.** If you need something that is missing, add it to `DesignSystem` and to this page, then use it. A one-off inside a feature is how screens drift apart.

## What it should feel like

- **Calm and warm.** Soft paper surfaces, dark ink, one deep green. Nothing shouts.
- **Dense but tidy.** This is a tool for people who work in it all day. Fit a lot in, and keep it lined up.
- **Flat.** Surfaces part by a shade of colour and a thin line. Shadows are rare.
- **Colour has a meaning.** A colour is never there just to look nice. If it is on screen, it says something.
- **It answers.** Every click and hover gets a short, quiet reply.
- **It is our own.** No system-drawn controls. Everything is drawn with the same palette and type.

## Foundations

### Colour

All colours come from `Theme` (`Theme.swift`). Each one works in light and dark mode. Never write a raw `Color(red:...)`, `Color.black` or `Color.white` in a feature.

**Surfaces**, from back to front:

| Step | Use |
| --- | --- |
| `Theme.sidebar` | The sidebar. One shade under the canvas. |
| `Theme.background` | The canvas a pane sits on. |
| `Theme.card` | A card, a header band, a sheet footer. One shade over the canvas. |
| `Theme.field` | A text field or a quiet control. |
| `Theme.sunken` | A row inside a card, where `field` would look like a control. |
| `Theme.statusBand` | The thin line of state under a header. |
| `Theme.scrim` | The dimming over the window behind a dialog card. |
| `Theme.terminal` | Command output. Dark in both modes. |
| `Theme.paper` | A design's sheet. White in both modes, since it is the page a design is drawn on. Marks drawn on it, such as pins or the picker's label, take `Theme.paperInk` and keep their light colours in dark mode. |
| `Theme.deskDot` | The dots on the desk a design's sheet lies on (`DeskDots`). |

**Text** has three levels: the default, `.foregroundStyle(.secondary)` and `.foregroundStyle(.tertiary)`. Use the default for what people read, secondary for what explains it, and tertiary for what they can ignore. Secondary text that lies on a wash of colour, such as a post on a swarm's board or the swarm band, takes `Theme.secondaryTextOnWash`, which is a step deeper on paper and a step brighter on charcoal so it stays readable.

**Lines**: `Theme.border` goes around a surface. `Theme.hairline` is a rule between two things. Draw a rule with `Hairline()`, which takes the colour and `axis: .vertical` for one that stands. `Theme.settingsBorder` and `Theme.settingsHairline` are a stronger pair for places where the normal lines are too faint to see.

**Meaning**. Each of these says one thing, everywhere:

| Colour | Says |
| --- | --- |
| `accent`, `accentFill`, `dotOn` | Ours, chosen, running fine. `accentFill` is for filled buttons. `selectionWash` lies behind the picked row of a list or menu. |
| `onFill` | Words and marks on any filled control or filled dot. |
| `pinNeutral` | A second opinion's note that is only worth a look, as a pin on paper beside the red and amber ones. A kept note's pin takes `dotOn`. |
| `dotOff`, `dotGone` | Off but able to come back, and gone for good, such as a removed swarm member. |
| `attention`, `attentionText`, `secret` | Stopped and waiting for a look. Words sit on `attentionWash`, edged with `attentionEdge`. |
| `warningText` on `warningBackground` | Something went wrong. `warningEdge` is the line round it. |
| `ConcernTone` | Which of those two a concern is: `.failed` went wrong, `.choice` waits for a look. It hands out the ink, wash and edge, so a list that holds both never shows them in one colour. |
| `addition`, `deletion` | Lines added and removed. `deletion` is also the colour of a delete action. Each has an `...NSColor` twin for AppKit text, and a line's band is the same colour, faint. `deletionText` is the red read as words on a red wash, and `deletionTextOnWash` is the red of a removed-lines count on a wash of another colour, such as the swarm band. |
| `merged`, `mergedText` | A merged pull request, in GitHub's merge purple. Nothing else wears it. A pull request's states take their colours from `PullRequestTone`, which the session chip and its card both read: amber in review, green approved, red changes requested or closed, grey draft. Each state's badge sits on its own wash: `inReviewWash`, `approvedWash`, `changesRequestedWash`, `mergedWash`, `closedWash`. |
| `additionEmphasis`, `deletionEmphasis` | The words that changed within an added or removed line: the same colour as the line's band, a step stronger. Each has an `...NSColor` twin. |
| `plan` | Read only. Nothing will be changed. |
| `brand`, `listen...` | The app itself. Lime on screen means the microphone is open. |
| `showcase` | A Design session going all out. |
| `projectTint(for:)` | A project's own colour. The same one wherever the project shows up. |
| `board`, `boardInk`, `boardTint` | A message board: its tile, its glyph and its bars on a chart. It is the brown of the project wheel, which no project is given, so a board is never taken for a project. A board that belongs to one project wears that project's colour instead. |
| `agentClaudeCode`, `agentCodex`, `agentCopilot`, `agentKiro`, `agentOpenCode` | An agent's own colour, as the tile behind its symbol wherever it speaks (`ReviewAvatar`, `LineupTiles`). The rest of a lineup sits on the second opinion's plum. On the header rail the lineup stays grey until pointed at. |
| `crown`, `crownEdge`, `figureInk`, `figurePaper` | The parts of a bobblehead that are not its agent's colour: the coordinator's crown, the dark of a cap's peak, and the paper edge round the picture. They are the same in light and dark, since they are a drawing of a thing and not a state. |
| `RailTint.coordinator`, `RailTint.workers`, `RailTint.verifier` | Identify a member by role and join order throughout the plan, Timeline and Activity. Agent choice keeps its provider colour. |
| `RailTint.swarm` | A swarm: its seat, its mark, the task that started it and the tools on its rail. The olive a workspace wears, since both are a group. |
| `RailTint.deletion` | A command on a rail that deletes, such as End swarm. The `deletion` red as a rail tint, kept at rest. |
| `swarmFloor`, `swarmStrip`, `swarmPlate`, `swarmRail`, `swarmEdge` | The swarm uses an olive wash on the band, a deeper shade on the board timeline and the deepest shade behind the selected member. The rail and rules mark the edges. |
| `RailTint` | Which tool this is, while it is pointed at. Each header rail shortcut has one, set by its `RailTool`, and it shows only under the pointer or keyboard focus, as a wash behind the seat, the glyph's ink and a square dot in the tooltip. The colour follows the tool into the panel it opens: the glyph at the head of that panel takes `RailTool.mark`. An open seat keeps the accent, since green means chosen. |
| `chartSeries` | Chart lines, in a fixed order. A series is never red: on a chart, `deletion` means a reading past its limit or a failed span. |

Where a colour has a `...Text` twin, use the twin for words and the plain one for dots and fills. The twins are tuned to be readable, and `WarningContrastTests` checks them. For a badge, lay the plain colour faintly behind its twin with `Theme.wash(_:light:dark:)`, which takes a separate strength for each appearance.

### Type

Roles come from `Typography` (`Tokens.swift`). A role fixes the size and the face.

| Role | Looks like | Use |
| --- | --- | --- |
| `heading` | Serif 28 | The main heading above a full-width review. |
| `display` | Serif 22 | The name of a whole screen. |
| `Size.figure` | Serif 34 | The one number a stat tile is there to show. Set with `.scaledSerif`. |
| `title` | Serif 17 | The name of a pane, sheet, card or empty state. |
| `body` | 13 | Text that is read: a sentence, a row's name, a field's value. |
| `detail` | 12 | The sentence under a name. |
| `label` | 12 semibold | The words on a control. |
| `caption` | 11 | A fact beside the main text: a time, a count, a hint. |
| `micro` | 10 semibold | A badge or a count. |
| `code` | Mono 12 | Code and command lines. |
| `data` | Mono 11 | A value the machine made: a path, a branch, an id. |
| `caps` | Mono 10 capitals | The name of a state or a kind. Set it with `.capsText()`. |

- **Three faces, three jobs.** Serif names things. Sans is for reading and for controls. Mono is for anything the machine wrote.
- **Two weights.** Regular for reading, `.weight(.semibold)` for a name or a label. Medium is kept for warnings. Do not use bold.
- **Whole sizes only.** No 11.5 or 12.5.
- **Icons follow their text.** An SF Symbol beside a label takes the label's size and weight. A glyph that stands alone, such as a small chevron or a large empty-state mark, may set its own size.
- **Reading text scales.** The transcript, tool output, diffs and the terminal follow the size the person picked. Use `.scaledText`, `.scaledMono` and `.scaledSerif` there, with a size from `Typography.Size`. The chrome around them stays fixed.
- `Font.logo` is only for the wordmark.
- `BrandWordmark` draws the Code Station name in Sora, in `Theme.accent` at rest. Pass the brand bar's hover state and pointer position to flow green, teal and gold through the fixed text mask on hover. It keeps the text's size and accessibility label, uses `Theme.wordmarkColours` for both appearances and follows the reading scale. Reduce Motion gives hover a still gradient. Keyboard focus never starts playback.
- `BrandMetrics` keeps the sidebar lockup's drawing size, layout size, owner label and gap fixed. The mark uses the original nine-dot geometry from `AppMark`; only its dots move during the hover orbit. The tile and text container stay anchored.

### Space

Gaps and padding come from `Space` (`Tokens.swift`).

| Step | Points | Typical use |
| --- | --- | --- |
| `xxs` | 2 | A name and the line under it. |
| `xs` | 4 | An icon and its label inside a chip. |
| `sm` | 6 | Parts inside one control. |
| `md` | 8 | Controls side by side. The default gap. |
| `lg` | 12 | Rows in a group. Inside a card. |
| `xl` | 16 | Groups in a section. |
| `xxl` | 20 | The edge of a pane. |
| `xxxl` | 24 | Sections on a page. |

Two steps have a name of their own, because whole screens line up on them:

- `Space.pane` (20): from the edge of a pane, a band or a sheet to what it holds. The header, the content and the footer all start on this line.
- `Space.card` (12): from the edge of a card to what it holds.

Things that belong together sit closer than things that do not. If two gaps look almost the same, make them the same.

### Shape

Corners come from `Radius` (`Tokens.swift`), picked by what the thing is.

| Step | Points | Use |
| --- | --- | --- |
| `tag` | 4 | A chip, a badge, a keycap. |
| `inset` | 6 | A control or row inside another surface, such as a line in a menu. |
| `control` | 8 | A button, a field, a row in a list. |
| `card` | 10 | A card. |
| `floating` | 12 | A menu, a popover, a dialog. |

A shape inside another takes a smaller step than the one around it. A pill or a meter is a `Capsule`.

Draw a surface with the helpers in `Theme.swift`, which pair the fill with its line: `.cardSurface()`, `.fieldSurface()`, or `.surface(_:cornerRadius:)` for another fill.

### Control height

How tall a button, a field or a dropdown stands comes from `ControlHeight` (`Tokens.swift`).

| Step | Points | Use |
| --- | --- | --- |
| `xs` | 20 | A glyph button in a line of text or a dense row. |
| `sm` | 24 | A control inside a row, a chip line or a card's own header. |
| `md` | 28 | A control in a header band or beside a field. `GlyphButton` and the header rail use this. |
| `lg` | 32 | The standard: a sheet footer, a form, a text field, a button on its own. `ActionButton` uses this. |
| `xl` | 36 | The one action an empty pane or a whole form is there to offer. |

`FormMetrics` supplies `dialogWidth` for compact forms, `sheetWidth` for project sheets, the guidance editor height and stacking breakpoint. `FormPair` places two fields side by side and stacks them when the dialog is narrow. Pass `minimumWidth` when pairing larger sections, such as a form and its preview. `ReviewMetrics` supplies the ask, preview, receipt and findings dimensions.

`FormRow` places a label in a 68-point column beside flexible content. Below 360 points it stacks the label above the content. Give it one child for content that shares the same inset without a label.

Controls that share a row share a step. Pass the step to `ActionButton(height:)` and `GlyphButton(side:)`, and give a hand-drawn control the same step with `.frame(height:)`.

`FileReferenceMetrics` supplies the compact file menu, reader, outline and reading widths. `FileReferenceSubject` keeps a filename and optional path readable with middle truncation, while `FileReferenceMark` is the plain document mark used in menus and flights. `DocumentLoading` shows a reading skeleton with a `LoopSpinner` while a file arrives. A `.fileSubject(path)` menu entry gives file actions their 256-point menu and 32-point rows; `MenuItem.help` carries a disabled action's tooltip and accessible reason.

`DispatchMetrics` supplies the sizes of the Dispatch sheet: the request list, the address card, a parameter row and its columns, and the response header.

`SkillsMetrics` sets the Repertoire sheet: its size, the width of each agent's column (104, enough for one control), the height of a package row, the filter field and marketplace menu, and the counts column on a marketplace's card.

`RemoteMetrics` sets the Other Machine page: the width of its list of sessions, how wide the open conversation reads, and the height of its prompt field.

`PairingMetrics` sets the phone pairing dialog: its width, the stage on its left and where the mark and the code sit on it, the rings round them, the badge and chips, and the rows and boxes in its right-hand column.

`DisclosureMetrics` sizes a chevron that opens and closes a row, and its answer to the pointer: the slot and the seat, the glyph, how far it leans (24 degrees) and sinks under a press, the lift of the tile beside it, the slips under that tile, and how far the open cards gather.

`TileMenuMetrics` supplies the sizes of a `TileMenu`: its width, the height of a row, the tile behind a row's mark, the heading, the tick, the lines the foot holds, and the room kept for the foot under a list long enough to scroll.

`UnfoldingMenuMetrics` supplies the sizes of an `UnfoldingMenu`: its width when it does not take its control's, a row at rest and open, the heading an open row keeps, the mark on a row and the chip on a tile, the two boxes that say a row splits, how far the words travel, how much accent a tile under the pointer takes, and what a press adds.

`HandoverMetrics` sets the width, gutters and column breakpoints of a page in a swarm's room, and the widths of its evidence readers. A page narrower than `columns` stands its cards one under another.

`SwarmCanvasMetrics` sets the timeline lanes and ruler, how many lanes show before the timeline scrolls and the share of the pane it may take, the columns and height of an activity row, the pane width under which the rows of Activity fold onto two lines, the widest line of the thread with the coordinator, the New swarm dialog card, the lanes of the plan on its Team step and where along the trunk its forks, checks and merges stand, where a swarm's weave ends (the room past the last moment, the merge node and the chat hub), and the row and columns of the team roster. `StepTrackMetrics` sets how far a stop that cannot be opened dims and how far the ring of a stop that completes reaches.

`WorkRibbon` draws a stage or interval of work in a member's colour. It keeps the full accessible name when only a symbol or a short mark fits. Hatching marks work in progress and a stronger outline marks the selected action. Pass `failed` for work that ended in an error: it takes a red trailing edge and says so to a screen reader.

`WeaveLine` (`Layout/Weave.swift`) is one connector of a branch graph laid on a time axis, where each member has a lane and the lead's lane is the trunk. Pick the kind by what the line says: `.lane` for a lane itself, `.fork` for a brief that leaves the trunk and bends into a worker's lane, `.merge` for a branch that bends back into the trunk, `.route(lanes:)` for a post between two lanes at one moment, and `.step(turn:)` for a plan whose stages stand side by side. Draw it with `WeaveStroke`, which takes the owner's colour, thickens while `lit`, fades with `opacity` and draws itself once when it arrives. Under Reduce Motion it is simply there. A commit on a lane is a `WeaveBead`. Sizes come from `WeaveMetrics`. Do not draw a connector by hand with a `Path` in a feature view.

`BranchTracker` (`Layout/BranchTracker.swift`) says where one branch is, in a line that sits under a name: one bar for each step with the steps behind it filled in, then the step written out. The step it is on breathes until the last one is done, when every bar turns green. The word changes in place as the branch moves on. It draws no head and no name, so put it beside the ones the row already has. Sizes come from `BranchTrackerMetrics`.

`OpeningRow` (`Layout/OpeningRow.swift`) is a row in a log that opens in place to show its detail, for a list where a side panel would pull the eye away from the row. Give it a label and a detail. Closed, it answers the pointer with a fill. Open, it becomes a raised card and the detail folds out under the label on `Motion.reveal`, then folds away on `Motion.leave`. Pass `wash` and `rail` for a row that carries weight, such as a post in its author's colour, `dimmed` for a row that is set back, and `fresh` for a row that has just landed, which slides in while its rail draws. Under Reduce Motion it fades. It takes keyboard focus and shows a focus ring. Sizes come from `OpeningRowMetrics`.

`DecisionStrip` (`Layout/DecisionStrip.swift`) says the one thing that waits on the person across the full width of a pane: who asks, what for, the command it is about, and the buttons that answer it. It is the only part of a run that wears the attention amber as a surface. It drops the note and then the command before it pushes a button out. Show one strip at a time and count the rest in its detail. Sizes come from `DecisionStripMetrics`.

`SwarmMetrics` sets the heights for the running summary, the row of names, the finished result and the tucked line. It sets the seat widths and count limit, the width of Team, the member and question cards, the board and its timeline. It also sizes the heads, motion, sidebar crew, graph lanes, posts and event rows. For a session that owns several swarms it sets the height of the rail of stops and the widest a stop's name may be, the tile, step and name width of a named line on the sidebar card and how many lines a card shows before it folds, and the widest a room's thread may be. The graph has a maximum span so the posts still have room on a large team.
`CaseMetrics` sizes a case board, the kind of page Troubleshoot is built from: the reading widths of the brief and the report and the width under which their columns stack, the kit card and its label column, the leads column, the state mark and its line, the rail on a picked card, an evidence line with its number and thumbnail, the timeline's label column, flag rows, lanes, mark row and axis, a figure in a chain, a numbered step, the bars of a how-sure meter, the popover that explains a word, and the card that says how a run ended: its mark and the scalloped seal, the row it folds to, the column its actions keep, the reading width of its prose and how far the board may be scrolled before the card counts as out of sight.


`FindMetrics` supplies the sizes of the Find dialog: its width, the room its results take, a file's row and a line's row, the column a line's number sits in, the line that runs across the results when a filter changes, and the panel that lists every file type.

`LoadingMetrics` supplies the sizes of a `GhostBar`: a line of words and the quieter line under it, the usual lengths (a figure, a word, a label, a name, a sentence), a diff's line number, and the thickness of the rule a comet runs along.

`ScratchMetrics` supplies the sizes of a workspace with no project: the frame of its `AgentPair`, a seat and the wire, the greeting's reading width, and the name and member rows of the New workspace sheet.

`SettingsRuleMetrics` sizes a settings rule row that reads as one sentence, such as "After 5 days, Ask me first": the width its choice and deadline share, so every row ends on the same edge, and the height of the lifeline at the foot of the card. Below its stacking width, the sentence drops under the name and description.

`BlameMetrics` sizes the blame column beside a file's line numbers and the commit card it opens: the column (196), its rail at rest and lit, the date slot that keeps every author on one edge, the card (344), the five steps of rail strength from a commit two weeks old to one older than two years (`heat(step:)`), how much of the accent a commit's lines and the pointed line take, how long the pointer must rest before the card opens, and the author tile, the file strip and the age column of a last-change mark.

### Chart sizes

A chart in a reply is drawn by hand, so its sizes come from `ChartMetrics` (`Tokens.swift`): the height of the first lane and of the lanes under it, the rail above the plot where moments are named, the flags in it, the axes, the line and dot sizes, the bar and stat tile sizes, and the log rhythm strip. Take a size from there before writing a number in a chart view.

Transcript activity labels use `ActivityMetrics`. Mermaid preview heights and expanded sizes use `DiagramMetrics`. `DiagramStyle` carries the shared palette and reading size into web diagrams, including dark mode.

### Scroll cap

A block that scrolls inside a taller page, such as tool output, log lines or a trace in the transcript, grows with its content up to a cap from `ScrollCap` (`Tokens.swift`) and then scrolls.

| Step | Points | Use |
| --- | --- | --- |
| `short` | 220 | A few readings or the tail of a command's output. |
| `medium` | 320 | Log lines, or a document to read before answering. |
| `tall` | 460 | A whole trace waterfall. |

Set it with `.scrollCap(_:)` on the `ScrollView` (`Layout/ScrollCap.swift`), never with `.frame(maxHeight:)`. The modifier scales the cap with the text, and it keeps the block at its own height when the page offers less. A block that gives way makes the page measure shorter than it draws, and the end of the page can no longer be scrolled into view.

A list inside a card that already scrolls, such as the files in the second opinion receipt, uses `MenuContentScrollView` with a `maxHeight` instead, since it stops at its own edge rather than the page's. Pass `fade:` with the surface behind it and the bottom edge fades while more of the list is below. The receipt's height is `ReviewMetrics.receiptListHeight`: nine and a half rows, so the half row also says there is more.

### Depth

The app is flat. Its shadows are all in `Elevation` (`Tokens.swift`):

- `.elevation(.raised)`: a small part that slides over its track, such as a switch thumb or the chosen tab.
- `.elevation(.floating)`: a surface over the window. `.floatingCard()` already includes it.
- `.elevation(.lifted)`: a card that stands up off a picture, such as the code on the pairing stage.
- `.elevation(.onPicture)`: a small chip or badge sitting on a picture, so its edge still reads against a busy scene.

A part that is only lifted in one of its states switches between a step and `.none`.

Hover and selection are shown with colour, not with a shadow.

### Motion

Timings come from `Motion` (`Motion/Motion.swift`). Never write your own duration or spring.

| Curve | Use |
| --- | --- |
| `Motion.hover` | A colour settling under the pointer. |
| `Motion.control` | A control taking a new state. |
| `Motion.reveal` | Something arriving, or one pane swapping for another. |
| `Motion.arrive` | A large surface arriving, such as a dialog. |
| `Motion.pop` | A small mark landing, such as a badge. |
| `Motion.draw` | A line drawing itself. `Motion.drawDuration` is how long that takes. |
| `Motion.leave` | Anything put away. Leaving is always faster than arriving. |
| `Motion.flightAcross`, `Motion.flightDown` | A small mark carried across the window. Across eases out and down eases in, which bends the path into a curve. Going home uses `Motion.flightHomeDuration`, which is shorter. |
| `Motion.stagger` | The step between rows that arrive together, such as the files of a folder opening. Add it as a delay per row, and stop counting after a few rows so a long list does not keep the last one waiting. |
| `Motion.waitNoticed`, `Motion.waitSlow` | How long a read may take before the screen says it is reading, and before it says the read is slow. A read that lands sooner than `waitNoticed` shows no placeholder at all. |
| `Motion.ghostStep` | How far each `GhostBar`'s breath trails the one above it. |
| `Motion.ring` | A ring spreading out from a mark that has just landed. |
| `Motion.shake` | A refusal, such as a form sent empty: the thing shakes once and settles. Put `.shakes(_:)` on the thing and move its counter on inside `withAnimation(Motion.shake)`. It stays still under Reduce Motion, since the words that say what is wrong carry the meaning. |
| `Motion.wireRun`, `Motion.wireRunDuration`, `Motion.wireStep` | A dot running the length of a wire between two tiles, and the step between wires that each carry one. |
| `Motion.postFlight(over:)`, `Motion.postFlightDuration(over:)` | A post thrown from one head to another. The flight takes longer the further it goes, within limits, so a short hop is not slow and a long one is not a blur. |
| `Motion.figureHopDuration`, `Motion.figureDropDuration`, `Motion.shakeDuration` | What a bobblehead's head does once when something happens to its member: the hop for a post, the drop when it joins, the shake for a problem. |
| `Motion.confetti` | One burst of confetti, for work that is finished. Once, never a loop. |
| `Motion.flowPeriod` | One step of the dashes that run down a line while its owner works. Core Animation plays it. |
| `Motion.smokeSweepDuration`, `Motion.smokeLife` | A surface going up in smoke: how long the front takes to cross it, and how long a puff hangs in the air. |
| `Motion.doneHold` | How long a button keeps the words that say its work is done before its panel closes. |
| `Motion.jumpHold` | How long the ring round the target of a jump stays before it fades. |
| `Motion.wash`, `Motion.washDuration`, `Motion.drawCurve` | A wash fading off words just put into a field, or off a reading that has just changed. `wash` is the SwiftUI curve. `drawCurve` is `Motion.draw`'s curve for Core Animation. |
| `Motion.rail...`, `Motion.flood` | The header rail's signatures: each shortcut's act and loop lengths, the hand-off between seats, and the wash flooding in from where the pointer came. `Motion.railFanCurve` is `Motion.railFan`'s curve for Core Animation. |
| `Motion.popCurve`, `Motion.controlCurve` | `Motion.pop` and `Motion.control` for Core Animation. |
| `Motion.codeUnfold`, `Motion.codeFold`, `Motion.stageSettle` and the other `code...`, `halo...`, `badge...`, `echo...` and `stageNote...` entries | The pairing stage: the mark unfolding into the code and the code folding back, then, once a phone is in, the ring drawing round the mark, the badge landing, one echo going out and the note rising, each after its own delay. `Motion.tick` is one second of the time ring running down, and `Motion.paneStagger` is the step between the lines of a pane that arrive together. |
| `Motion.brandOrbitDuration`, `Motion.brandGleamDuration`, `Motion.wordmarkPeriod` | The brand's finite dot orbit, one entry gleam and repeating hover colour flow. Core Animation plays them without a frame clock. `BrandLayerView` cancels playback when the window loses focus or becomes hidden; another pointer entry is needed to start again. Exit returns to rest on `Motion.leaveDuration`. |

- Animate with `.motion(_:value:)`, so it turns off under Reduce Motion. Every transition takes `reduceMotion` and falls back to a plain fade.
- Inside a `Button`, put `.motion` on the label, not on the button. A change made by the button's own click does not carry the animation from a modifier on the button into its label, so the control snaps to its new state.
- When two views trade places on a condition, hold them in a `ZStack` and put `.motion` on the stack. On a `Group` the modifier lands on each view rather than on something that stays, and the swap snaps.
- Buttons and pills use `.hoverLift`. Rows use `.hoverFill`. Track the pointer with `.onPointerHover`. Pass `active: false` to `.hoverFill` for a row that stays in the list but has nothing to offer the pointer, such as the one already picked.
- A menu button that keeps its place in a row but shows only while the row is hovered, such as an overflow button, passes the row's hover to `.appMenu(revealedOnHover:)`. It fades in place and takes no clicks while hidden. It stays while its menu is open and until the pointer next moves after the menu closes, so the menu never hangs from an empty spot and the button never vanishes from under a still pointer.
- A plain button that does the same, such as a row's discard glyph, takes `.shownOnHover(_:)`. It fades in place, takes no clicks and no keyboard focus while hidden, and stays while a dialog it opened is up and until the pointer next moves after it closes. Wrap the row in `RowHover` so each row keeps its own hover and a hovered row does not draw the whole list again.
- Destructive actions sit behind an overflow menu, not in the row. The one exception is an action that always asks first in a `Dialog`, such as discarding a file's changes: it may sit in the row as a `GlyphButton` with `.shownOnHover`.
- A view that needs to know where the pointer is, such as where it came in, uses `.onPointerMove`. It hands over the point while the pointer is over the view and nil once it has left, and waits out a scroll the same way.
- Both also tell `PointerOverControl` when the pointer is on them. A control that draws its own answer to the pointer says so with `.reportsPointerOverControl`. A surface that reacts to a press anywhere on itself checks it, so a press meant for a button inside goes only to that button.
- Transitions: `.headerPage` for a tab page, `.popover` for a panel from a button, `.drawer(from:)` for a panel from an edge, `.unfold` for a compact form that opens in place under the button that asked for it (it settles a few points down onto its place), `.fadeIn` for plain new content, `.land(reduceMotion:)` for a small part that takes another's place once work is done, such as a cell turning to its installed state (it fades in and settles a hair down, and only fades under Reduce Motion), `.fold` for content that closes, `.hoverReveal` for actions that are added to their owner while the pointer is over it and removed when it leaves (they fade in and out). A menu button that keeps its place instead uses `.appMenu(revealedOnHover:)`.
- A mark carried from one place to another, such as a tile dropped into a group, is a `FlightView` drawn in an overlay above both places (`Motion/Flight.swift`). The flying view must be plain SwiftUI, since it is scaled on the way. Where it lands, `.landingRings(_:colour:cornerRadius:)` sends out two rings in its colour. Pass `single: true` for one ring, for a small mark such as a stop on a `StepTrack`. Under Reduce Motion neither is drawn: the flight lands at once. Several flights that set off one after another each take a `delay`.
- A head carried between two places is a `HeadFlight` (`Motion/Flight.swift`). It follows a `HeadCourse`: it leans into the move, rises a little off the straight line and, given a colour, trails a short streak. `lifts` is on for a head picked up and off for one set back down. Draw it in an overlay above anything that clips, and give it a plain drawing. When it lands, bump `bobbles` on the real head's `.headActs`, so it rocks once and sends out one ring.
- When the same part appears in both sizes of a surface, move it between them with `.handsOver(_:to:shown:on:)` (`Motion/HandOver.swift`). Keep both sizes laid out, give each twin the other's name, and share one `HandOverStage`. The old one fades as it sets off and the new one comes in from where the old one stood. It moves by an offset only. Pass `scales:` only for plain text or a plain drawing, never for a button or anything with a tooltip. A part with no twin takes `.stepsIn(_:)`, a line that is written out or drawn out from its middle takes `.writesOut(_:from:)`, a card that folds into its first line takes `.rollsUp(_:to:)`, and a view hidden under a flown stand-in takes `.swapsAtOnce(hidden:)`. Each one falls back to a plain fade under Reduce Motion.
- A floor that flooded out from a point goes back to it on `Motion.drain`, which is far quicker than the flood.
- Words put into a text field by a pick, such as a slash command chosen from the menu, are marked where they land with `TextWash.play(over:in:colour:)` (`Motion/TextWash.swift`): a short wash of the colour that fades on `Motion.washDuration`. Core Animation plays it, so the text is not drawn again, and an edit clears it. Leave it out under Reduce Motion.
- A bar chart over time answers a change with `ChartMotion` (`Motion/ChartMotion.swift`). A change of stretch is a zoom: the time axis moves from the old stretch to the new one with `ChartMotion.zoom`, the old bars squeeze into their place on the new axis as they fade (`zoomLeave`), and the new bars grow up from `zoomGrowth` of their height (`zoomArrive`). Place bars with `ChartMotion.place(_:in:width:)` so both sets share one axis. A change of what the bars measure, or of whose share they show, is a re-stack: the bars keep their places and each takes its new height on `ChartMotion.restack(bar:of:)`, left to right. Home's glance plays `RibbonEntrance` first, when Home opens on a full day. Under Reduce Motion there is no entrance, no zoom and no re-stack.
- A line chart arrives by drawing itself: the lines draw left to right on `ChartMotion.lineDraw`, the washes fade in behind them, each marked moment lands as the line passes it (`ChartMotion.landed`), and the end dots grow last (`ChartMotion.endDot`). A change of view moves the time axis and every scale together on `ChartMotion.zoom`. Bars, log volume bars and trace spans grow from `zoomGrowth` of their size on `ChartMotion.restack`, and stop taking turns after `staggerLimit`. A headline number counts up on `ChartMotion.count`. A chart that streamed into a reply plays none of this. Under Reduce Motion nothing draws, zooms, grows or counts.
- A link that takes the person to something further down a list, such as a chip on a `ConcernStrip`, scrolls to it and rings it once with `.jumpRing(_:cornerRadius:)` (`Motion/JumpRing.swift`). Pass a count that goes up with each jump. The ring comes up on `Motion.reveal`, holds for `Motion.jumpHold` and fades. Under Reduce Motion it is a still outline that is taken away again.
- Rows that arrive together, such as the rows of a card that opens, take `.arrivesInTurn(index)` (`Motion/Arrivals.swift`): each fades up a step of `Motion.stagger` after the one before, and the count stops after a few rows. Under Reduce Motion the rows are simply there. In a lazy list pass `active:` and keep it on only while the list lands (`Arrivals.window` is how long that takes), so a row scrolled into view later does not play.
- A line that is the news itself, such as the cause on a card that has just landed, takes `.wipesIn(active:after:)` (`Motion/Arrivals.swift`): it is uncovered from its leading edge on a draw curve, after a delay if it follows something else. Keep `active` on only while its card lands. Under Reduce Motion the line is simply there.
- A reading that changes in place because of something the person did, such as a count on a status band, takes `.washes(on:)`: a wash of the brand colour behind it that fades on `Motion.washDuration`. Pass a `colour` to mark something else, such as a row that has just been added in its project's colour. Nothing plays on first appearance or under Reduce Motion. Set `active: false` to cancel a receipt when its action is put away or paused.
- A loop that runs while something works is played by `LayerLoop`, not by a SwiftUI clock. `Breathing` takes a `delay`, so a row of marks can breathe in a wave. `Breath.slowPeriod` and `Breath.deep` give the slower, deeper breath of a dot that waits on someone else, such as a phone that has not scanned the code yet.
- Two marks that stand one above the other, such as a lead and a member of its team, are tied by a `Wire` (`Motion/Wire.swift`), drawn as a `WireLine`. A solid one draws itself on `Motion.draw` and is pulled back on `Motion.leave`. A dotted one stands for a tie that is not settled yet. Something handed down the wire is a `WirePulse`: one dot per wire, once each time its trigger changes, never a loop. Under Reduce Motion the wires are simply there and no dot runs.
- Something on its way along a line, such as a request sent and not yet answered, is a `CometLine` (`Motion/CometLine.swift`): a streak that runs the length of the line it is given. Under Reduce Motion the line is lit and holds still. When the thing lands, a `LandedLine` in the comet's place draws the line full and lets go. `CometPath` runs the same streak along a bent path over a dotted ghost of it, for something that will be a line once it arrives, such as a chart still being written. Under Reduce Motion only the ghost is drawn.
- An upright line whose owner is at work, such as a working member's lane on a swarm's board, carries `FlowingDashes` (`Motion/LayerLoops.swift`): dashes that run down it on `Motion.flowPeriod`. With `axis: .horizontal` it is laid flat and the dashes run toward the leading end. Under Reduce Motion nothing is drawn, so say the state in words and with a mark too.
- Something said by one member to another, such as a post on the swarm band, is a `PostFlight` (`Motion/PostFlight.swift`): a bead with a short comet tail thrown along a `PostArc` over the heads between them, a thread drawn behind it that fades, and two rings where it lands. The bead is a diamond for a brief. Work handed over, such as a merge, takes a flat path under the heads. Its sizes come from `PostFlightMetrics` and its time from `Motion.postFlight(over:)`. It plays once and says when it is over. Leave it out under Reduce Motion. Something that is carried and not said passes `duration:` and `threaded: false`.
- A session at work on a line that names it, such as a pill on Home's map, can wear `WorkWaves` (`Motion/LayerLoops.swift`) in place of its light: five thin bars that rise and fall in a wave. Give the mark beside it the same width, so titles line up down a column. Under Reduce Motion the bars stand still.
- A blank page waiting for its first design is a `SketchBlocks` (`Layout/SketchBlocks.swift`): faint blocks in a rough layout that hold still. While the design is built, the caption over it carries a `PaintingBrush` (`Motion/PaintingBrush.swift`): the brush comes down, paints one short stroke, lifts and goes back while the stroke fades. With `active` off, or under Reduce Motion, it rests at the end of a finished stroke.
- A wait that is close to its end is a `TurningHourglass` (`Motion/LayerLoops.swift`): it turns over every few seconds while `turning` is on. With it off, or under Reduce Motion, it stands still.
- A surface that is ended for good, such as a swarm's band, goes up in `SmokeAway` (`Motion/SmokeAway.swift`). Take a picture of it with `SurfacePicture` (put a `SurfacePictureProbe` in its background) before anything covers it, hide the real view, and lay `SmokeAway` over where it stood, with room above for the smoke. A front burns across the picture, and each `Burst` puffs in its own colour as the front reaches it. Only the picture moves, so nothing AppKit-backed is transformed. It never takes clicks and never holds the work up. Under Reduce Motion skip it and fade.
- A `CometLine` runs from the leading end to the trailing one. Pass `reversed: true` for something sent back the other way.
- A header rail shortcut gives its seat a `tool:` (`Motion/RailSignature.swift`). Its glyph is drawn as layers by `RailGlyph` and plays a short act while pointed at, never at rest. One wash per rail (`.railWash()` on the row, `.railSeat` on each seat) floods in from where the pointer came, slides from seat to seat and leaves on `Motion.leave`. The seat's hint slides with it: a `Tooltip` with `glides: true` waits `Motion.railHandoff` for the next source and moves there on `Motion.control` instead of fading out and in. Keyboard focus shows the colour without the act. Under Reduce Motion the colour and wash stay as a plain fade, with no act, slide or flood.
- A disclosure chevron says what a click will do before the click (`Controls/DisclosureHover.swift`). Under the pointer a round `DisclosureSeat` in the owner's colour floods in from where the pointer came on `Motion.flood`, the glyph takes the owner's ink on `Motion.hover`, and it leans toward the other state on `Motion.control`. On a closed row the owner's tile lifts a hair and up to three slips slide out under it on `Motion.pop`, a step of `Motion.stagger` apart: amber for a session that needs someone, green for one at work, the owner's colour for the rest. On an open row the cards gather up toward it instead, last one first, with `.sidebarRailGather`. A press sinks the glyph and deepens the seat. Everything returns on `Motion.leave`. After a click the lean stands down, so the chevron rests on its true angle, and `DisclosureArming` brings it back when the pointer next moves. Only the glyph is turned or scaled, and the seat, slips and gather are drawn outside the layout, so no row moves. Keyboard focus shows a round `FocusRingStroke`, the seat and the ink as a fade, with no lean and no slips. Under Reduce Motion the seat, ink and slips fade in place and nothing leans, lifts or gathers.
- Motion confirms what the person did and never makes them wait. The brand wordmark's colour flow is decorative and runs only while hovered; other motion answers an action or shows work in progress.

The full motion rules are in `CLAUDE.md`.

## Layout

### A screen

From top to bottom:

1. **Header band**: `.headerBand()`. Normally 60 points tall, with the screen's name in `display` or `title`, and its actions on the right. Draw the name with `SheetTitle` (see Titles below).
2. **Status band** (optional): `.statusBand(padding:)`. 30 points tall. Says what state the thing is in, using the `Status...` parts.
3. **Sub header** (optional): `.headerBand(height: Theme.subHeaderHeight)`. 48 points tall.
4. **Content**: on `Theme.background`, inset by `Space.pane`. Sections are led by a `SectionRule`.
5. **Footer strip** (optional): `FooterStrip`.

The message board page keeps its settings beside the work. `SettingsRail` (`Layout/SettingsRail.swift`) holds the main column on the left and a 348 point column of `RailCard`s on the right. Each column scrolls on its own. In a pane too narrow for both, the rail folds under the main column. The rail owns the scrolling and the padding, so pass the main column as plain content.

Project and workspace overviews share `OverviewHeader` and `OverviewLayout` (`Layout/OverviewLayout.swift`). The header combines the name, repository health and actions. `OverviewPolicyLabel` shows the workspace's lifetime beside its name. Projects keep their view tabs and Git controls below the header. `SessionOverviewMetrics` sets the header and row heights, column widths and breakpoints.

`OverviewSessionTable` shows five sessions per page. The checkout column shows the branch and folder for a project session or the projects captured by a workspace session. Search, filters and sorting apply before paging. The related workspaces or projects sit beside Shortcuts below the table, followed by the summary cards: the session cleanup rule, where the project or workspace can be snoozed for a day, and then the message board summary. Each card grows with its rows. Reserve `emptyListHeight` for empty states. The cards scroll together and stack at 720 points. The sidebar opens as a drawer in windows up to 1000 points wide.

Use `SheetTitle` with a count and trailing controls over each list. Pass `showsZero: true` to keep the count visible when a search has no matches. A session table uses `DiffPair` and `DiffBar` with the sum of the two counts as the scale, so the bar shows each side’s share. Keep each row’s identity when the order changes. Use `.listRow(index:from:reduceMotion:)` for a staggered arrival, passing the edge for a page change. Use `.followingContentHeight()` on a list that should resize to its measured height on `Motion.flightAcross()` while the sections below move with it.

### A sheet

A header band with a `SheetTitle`, an optional status band, then the content, then a `SheetFooter`. The closing action is always at the bottom right, and Escape does the same thing. Sides are inset by `Space.pane`.

When the main action is off and the reason is not plain from the form, say what is missing at the left end of the footer, through the `leading` slot. Give the `SheetAction` the same sentence as its `blockedReason`, so the dead button shows it as a hint, and use `onBlockedClick` to play the sentence in again, so a click on the dead button still gets an answer. The New workspace sheet is the example.

When the way out is a choice of its own, such as keeping the current agent, name it with `dismissTitle` and write its key on the button with `dismissHint`, beside the main action's `hint`. A sheet that shows what the main action will do before it is clicked listens to the pointer through the action's `onHover`. The agent switch dialog is the example.

### Titles

A title names the thing. Everything else is shown, not written.

- **A name is a name.** No number and no sentence in it, so it never changes while the sheet is open.
- **One count, in a badge.** `CountBadge` sits beside the name and takes the colour of the state. A count that says nothing is wrong stays grey.
- **Facts are readings.** Thresholds and what is at stake go on the status band, and change in place as the list changes.
- **The why is one click away.** An explanation that is read once goes behind a `WhyButton`, not under the name.

A dialog shows the mark and the name, with no badge. Its mark takes the colour of what will happen.

### A card

A `.cardSurface()` padded by `Space.card`. Rows inside one card are split by a hairline, not drawn as cards of their own. A card does not sit inside another card. Use `Theme.sunken` for a block inside a card.

## Parts

Use these before drawing anything by hand. All paths are under `Sources/MenuBarApp/DesignSystem`.

**Actions** (`Controls/Buttons.swift`)

| Need | Use |
| --- | --- |
| A button with words | `ActionButton`. Pass `count` for a `CountBadge` beside the label. The tone says how much it matters: `.green` or `.dark` for the main action, `.outlined` beside it, `.danger` to delete, `.caution()` for a command that stops or ends work and sits among quiet controls: it rests as a card and takes the warning wash under the pointer. Pass `marked: true` to keep its words in the warning colour at rest. `.quiet()` is for an action repeated on every row of a list, such as Install: words alone at rest, and a card and border once the row passes `outlined: true` while it is under the pointer. One main action per screen or card. A button's icon plays its part once with `.actOut` when it is clicked. |
| A destination in a toolbar | Use `ActionButton` with `.toolbar(selected:)` on a shared card. The current destination takes an accent wash and a filled icon. In the sidebar, Tools stays selected on the library and each tool page. A `HeaderRailDivider` separates it from the settings menu. |
| A button that is only an icon | `GlyphButton`, with an `.appTooltip` that names it. Use `circular: true` for an opaque round button that overlaps a surface's edge, and `raised: true` for a card-and-border square that stands beside buttons with words. Use `bare: true` for a close mark in a card's corner: no edge at rest, only a fill under the pointer. Give `wash:` a rail tint for a button that holds that colour while what it opens is showing. |
| A small link in a line of text or a header | `InlineLink`, `GlyphLink`. `InlineMenuLink` for one that opens an `.appMenu`. |
| A small accent action under a result, such as a follow-up for the agent | `InlineAskButton`. It ends in an arrow when the click sends something on; pass `arrow: false` for one that opens a fold in place. |
| Copy to the clipboard | `CopyButton` |
| Add a new item to a list | `NewItemButton` |

**Choices and input**

| Need | Use |
| --- | --- |
| Pick one from a list | `.appMenu`, or `OptionMenu` for the ready-made dropdown. A menu with more than one kind of row can label each run with `.heading`, and say what the rows do with a `.note`. Pass `opens:` a counter to open the menu from a key or an event, the way a click would. A focused menu button also opens on Space, Return, Arrow Up and Arrow Down. Use `disclosure: true` on an `ActionButton` to show a `MenuChevron` that turns when the menu opens. Set `menuChevronEdge` to `.top` for an upward arrow like the one on Add. Pass `edge: .top` to `OptionMenu` near the foot of a dialog, so its menu opens upward over the dialog. |
| Pick one thing whose choices need a few words each, such as a model | A `.tiles` menu entry holding a `TileMenu` (`Controls/TileMenu.swift`), opened with `.appMenu`. It is the whole menu: a heading with the choice's `icon`, `title` and `role`, then rows `TileMenuMetrics.row` tall, each a tile with the choice's `icon`, its name over a `caption`, and the tick. The tile is plain on every row but the pick, which sits on a solid fill that slides to a new pick on `Motion.control`. A caption is a few words on one line, never a sentence, and is cut short when it runs long. The sentence belongs to the foot, which says what the pick comes to, and shows a row's own `hint` while the row is under the pointer or has keyboard focus. The foot never changes height, so keep each sentence short enough for its `TileMenuMetrics.footLines` lines. A row's mark plays its part once with `.actOut` when the pointer comes to it. A pick closes the menu. Up and Down move and wrap, and Return or Space picks. |
| Pick a kind of thing, then one of the few ways to make it | An `.unfolding` menu entry holding an `UnfoldingMenu` (`Controls/UnfoldingMenu.swift`), opened with `.appMenu`. It is the whole menu. Each row has a mark, a name and a subtitle, and a row with `options` wears two small boxes at its end to say it splits. A click opens it in place: the row grows on `Motion.control`, its words lift away, its name stays as a small heading with a chevron, and its options part as tiles side by side, each with a chip, a name and a two-line `detail`. The subtitle should name the options, since they are out of sight until the row is opened. A row opens on a click and never on hover, and stays open when the pointer leaves. Only one row is open at a time, so opening a second closes the first and the menu keeps its height. The menu always takes the room of its open height, so its place is fixed and a row grows away from the control it hangs on. The heading, Escape and opening another row fold a row back on `Motion.leave`, and a second Escape closes the menu. The open row is `MenuPresenter.unfolded`, and every menu opens with its rows closed. A tile under the pointer or with keyboard focus takes an accent wash, an accent edge and a filled chip, and its mark plays once with `.actOut` as it lands. Tiles are moved and faded, never scaled. Up, Down and Tab walk every row, heading and tile in sight, Left and Right move between an open row's tiles, and Return or Space opens a row and puts focus on its first tile. A tile whose name is cut short passes its full `name` for assistive tech. Under Reduce Motion the sizes land at once and the words fade. Sizes come from `UnfoldingMenuMetrics`. |
| A small whole number, stepped up and down | `CountStepper` (`Controls/Choices.swift`): minus, the number, plus. The number rolls as it changes. Pass `quiet: true` while the number is only a suggestion. |
| Pick one of a few, all visible | `ChoicePill`s in an `HStack`. Pass `height:` a `ControlHeight` step when the pills share a row with other controls, such as a card's own header. Pass `count:` for how many items a filter covers, and `attention: true` for a choice with something waiting behind it, such as updates: it wears the attention wash until it is picked. |
| Pick one of a few as a segmented track, such as the subject of a review | `ChoicePill`s with `icon:` and a shared `thumb:` namespace, in an `HStack` on a `Theme.field` track. The fill slides to the pick on `Motion.control`. A choice that needs a sentence takes `detail:`, and `reading:` adds a mono line under it for a figure the machine made, such as how big the choice is. |
| A choice in that row that carries a value of its own, such as which branch to compare with | `MenuChoicePill` (`Controls/MenuChoicePill.swift`), beside the `ChoicePill`s. The words pick the choice; the chevron opens an `.appMenu` of values, and so do the words once the choice is picked. Pass `monospaced: true` for a value the machine made, such as a branch. |
| Pick how much, from narrow to wide | `ScopeTrack` (`Controls/ScopeTrack.swift`): stops in order, a knob that slides to the one picked, arrow keys to move along it |
| Turn on any number of a few, all visible | `ToggleChip`: a tick and a tint when on. `ToggleChip(fixed:)` for something always included, shown with a lock. Pass `warns: true` for a choice with a cost, and `monospaced: true` for a title the machine made, such as a file type. |
| Change how the text in a field is read, such as Match case in a search field | `FieldToggle` (`Controls/FieldToggle.swift`), at the trailing end of the field after a standing `Hairline`. A small mono glyph, `ControlHeight.sm` tall, that takes a `ToggleChip`'s tint and edge when on and fills under the pointer. The glyph hops once when it is turned on. The glyph is only a drawing: give it a `name`, which is what is spoken, and a `hint` when the tooltip should carry its key. Pass `cupped: true` to draw the whole-word cup under the glyph. |
| Pick one, each with a sentence | `OptionRow`. Under `.disabled` it dims and ignores the pointer. |
| On or off | `.toggleStyle(.appSwitch)`, `.toggleStyle(.appCheckbox)`, `SettingsToggleRow`. Use `.appSwitch(warns: true)` or `SettingsToggleRow(warns: true)` for a switch with a cost, which turns the attention colour when on. |
| Tick off a changed file as read | `ViewedToggle` (`Controls/ViewedToggle.swift`): an outlined pill with a `CheckboxMark` and "Viewed". `ControlHeight.md` in a pane's header, `.sm` in a card's own header. Pass `edited: true` for a file changed since it was ticked, which gives the pill an amber edge. Kept apart from a row's commit checkbox so the two never read as one. |
| A number in a range | `AppSlider` |
| A canvas zoom | `ZoomSlider` (`Controls/ZoomSlider.swift`): a short track that is even in steps of doubling, with a notch at actual size that catches the knob on a drag and on the arrow keys. The knob glides on `Motion.control` when the zoom changes from somewhere else, such as Fit, and follows the pointer while dragged. Pair it with the percent as a button that goes to 100%. |
| Text | `.appTextField()`, `AppTextEditor` |
| Prose a person writes, such as a prompt, a reply or a commit message | `AppTextEditor`, or a text view built on `ProseTextView` (`Controls/ProseTextView.swift`) when a field needs its own AppKit view. It underlines misspelt words with the system spell checker while "Check spelling as you type" is on, and never corrects them. Code, paths, commands, `{{holes}}` and identifiers are left unmarked (`ProseSpelling`). A right-click opens the app's menu with the spelling guesses, Learn and Ignore, then Cut, Copy, Paste and Select All. Pass `isFocused` to `AppTextEditor` to move focus into it, since SwiftUI's `.focused` does not reach the AppKit text. |
| One line of text the machine reads, with some words tinted | `TintedLineField` (`Controls/TintedLineField.swift`): pass a `Mark` for each stretch to tint, such as the `{{property}}` and `:name` parts of an address, and `lit:` for one to light up for a moment. The tint is painted over the text and is never part of the value. Return submits and Tab moves on. |
| A whole number, typed or stepped | `NumberField` (`Controls/NumberField.swift`): a range, a step for the arrows, and the unit beside it. Widths come from `NumberFieldMetrics`. A number typed past either end lands on that end. Use `validatesEntry: true` to keep invalid text visible with a correction instead; Return or leaving the field saves a valid whole number, and Escape restores the saved value. Add `revertsOnBlur: true` when leaving the field with invalid text should restore it too. Pass a `prefix` such as "+" for a count added to another one, `warns: true` for a count that ends in a deletion, which puts the field on the warning wash, and `inlineCorrection: false` where the row must keep its height and the correction is said somewhere else, such as a footer. Arrow Up and Arrow Down step the number while the field has focus. Always use this mode when applying an intermediate value could discard data, such as terminal scrollback. |
| A count of days | `DayField`, a `NumberField` in days. Pass `width: NumberFieldMetrics.twoDigitWidth` in a row with no width to spare. |
| A file or folder | `FilePicker` |
| A label over a field | `LabeledField` |
| A key beside its value | `LabeledRow` |
| A reviewer's model or effort menu | `SeatPill` (`Controls/SeatPill.swift`), with `.appMenu`. Pass `form: true` to fill the available width and wrap long labels, keeping a minimum `ControlHeight.sm` height. The default stays compact. |
| A keyboard shortcut the person sets by pressing it | `KeyRecorder` |
| Sort a sidebar by dragging its rows, or drop one row into another | `.sidebarDrag(_:reorders:drags:drag:onMove:)` (`App/Navigation/SidebarReorder.swift`), with one `SidebarDrag` state per list. It draws the line where the row will land. Set `reorders` to false on rows the dragged one may not sit beside. |
| Sort a stacked list where the order itself means something | `.liveReorder(_:in:spacing:enabled:cornerRadius:state:onDrop:)` (`Controls/LiveReorder.swift`), with one `LiveReorder` state per list. The row follows the pointer after 5 points, so a click still reaches it, and the rows it passes make room at once on `Motion.control`. Read `state.preview(_:)` to show the order before the drop, such as the name on a button. Turn it off while the list is filtered, and give every drag a keyboard and menu twin (Move up, Move down). |
| Mark the first place of an ordered list that has a job of its own | `LeadSlot`: a dashed accent frame with a caption, drawn as a top-aligned background of the list. Leave `LeadSlot.topRoom` above the first row and `LeadSlot.inset` on each side. |
| An empty place that something can be put into, such as a seat for a pick or a last row that adds one more | `.dashedSlot(_:cornerRadius:filled:)` (`Layout/DashedSlot.swift`): a dashed edge in the given colour, over a faint wash of it when `filled`. |
| A design laid out like a sheet of paper | The parts in `Layout/Artboard.swift`, sized by `ArtboardMetrics`. `DeskDots` is the desk: dots that pan and zoom with the sheet, halving or doubling their step so they never turn into a wash. `CropMarks` lie over the sheet's frame and draw a printer's mark off each corner; a new `snaps` value throws them out and lets them spring back, which is how a fit says it landed. `ArtboardTag` is the line above the sheet: its shape, its name, which rolls to the next one, its size in mono, and a seal when the design has been handed off and is unchanged. `ArtboardGlyph` is a screen's shape as a small outline, wide for a desktop page and tall for a phone, for anywhere a screen is named, such as the screen switcher. The desk keeps `DeskMargins.desk` round a fitted sheet: room for the tag above and the conversation tab below. |
| Say whether a shortcut is a command or a prompt | `KindTile`: the terminal fill for a command, the leaf `userMessage` fill for a prompt. Pair it with the verb (Run or Ask), so the kind never rests on colour alone. |

**Structure**

| Need | Use |
| --- | --- |
| A painted banner at the top of a welcoming screen, such as Home or the first-run setup | `StationScene(height:)` (`Layout/StationScene.swift`): the train at a hillside station, crossfading to its night painting in the dark appearance with `Motion.ring`. `StationSky` rides on the painting: birds drift over the valley by day, stars twinkle in the open sky by night and glints flicker over the meadow, all as `LayerLoop`s that hold still under Reduce Motion. Lay the words over it on the left, where the painting is open sky; they rise into place with `Motion.arrive`, or fade with Reduce Motion. Size it on a full-width page with `StationSceneArt.bannerHeight(forWidth:)`. Keep it to a page's opening, not a working pane. |
| A tool's picture, or a tool in the Tools library | `ToolScene` (`Layout/ToolScene.swift`) names each tool's painting in the same world as the station: a radio telescope for MCP servers, a reading room for skills, a harbour for Docker, a mail plane for Dispatch, an express train for shortcuts, a station notice board for message boards and a signal box for settings. Draw it with `ToolScenePicture`, which fills its frame and crops both sides. `ToolSceneCard` is one tool in the library: the painting, then a mark, the name and one reading from `ToolReadings`, with an update dot when one waits. The whole card is the button; it lifts and its edge takes the accent under the pointer, and the cards arrive in turn with `.arrivesInTurn`. A tool's page starts with `ToolPageHeader`, which leads with `ToolsBreadcrumb` as the way back to the library and holds the tool's actions on the right. Under it comes `ToolBanner`: the tool's name in the serif, one sentence, and its painting on the right as a `ToolScenePanorama`, which fades into the paper and drifts in once when the page opens. A painting with a lamp in it can glow: `ToolSceneLantern` (`Layout/ToolSceneLantern.swift`) lays a soft flicker over the lamp as a `LayerLoop`, on the panorama only, since a card lifts under the pointer and a layer-backed part must not be scaled. Under Reduce Motion the glow holds still. A card with `flies: true` sends its painting across to the banner of the page it opens: the card tells `ToolSceneTakeoff` where its picture is, the panorama says where it will sit and waits, and `ToolSceneFlightLayer`, laid over the detail pane, grows the picture from one frame to the other on `Motion.arrive`. Under Reduce Motion nothing flies and the panorama fades in as usual. A page whose state matters before anything else passes a row of `BannerChip`s as the banner's accessory: each is a live reading that is also a shortcut, plain, `.waiting` (amber) or `.failed` (red), and the banner grows by one control's height to hold them. A page with readings of its own, such as Docker, puts the panorama on the right of its own first card instead, and a workbench such as Dispatch has no banner. A tool that is also opened from inside a session, such as Skills from Troubleshoot, takes a `ToolForm`: `.page` from the library, `.sheet` for that quick trip, so the person keeps their place. Sizes come from `ToolsMetrics`. |
| The name of a sheet, dialog or screen | `SheetTitle`: a `TitleMark`, the name and a `CountBadge`, with room for actions on the right |
| A count beside a name | `CountBadge`. Lands with `Motion.pop` and fades out at zero. |
| Each agent's copy of a server, on a row | `AgentMarks` (`Controls/AgentMarks.swift`): one `AgentCopyMark` per agent in a fixed order, filled in the agent's colour when up to date, an amber ring for an older copy, a hollow ring when not added and faint when the agent cannot hold it. The strip says every state in words as its tooltip and to VoiceOver. Put an `AgentMarkLegend` under any grid or list that uses them. |
| A cell in a grid of items by agent | `CoverageCell`: a small pill for one agent's copy. It is a button when there is a step to take (Update, Add) and plain words when there is not, with a spinner while `busy` and the reason as its tooltip. |
| When a transcript entry happened | `TimeStamp(date:step:)` (`Layout/TimeStamp.swift`): a tertiary mono caption in the format picked in Settings → Appearance, with the full day and second on hover. It reads `\.transcriptTimestamps` and draws nothing when stamps are off, when the date is unknown, or, for a step, when the person chose messages only. A row that puts something next to the stamp, such as a `·`, checks `stamps.shows(date, step:)` first, so the two never disagree. The day the stamps count from comes from `CalendarDay`, so "today" turns into "yesterday" at midnight. |
| The end of browser work in a transcript | `BrowserActivityRow` (`Layout/BrowserActivityRow.swift`): a neutral browser label and the activity's title, in place of a `browser-complete` directive. It marks the end of the activity, not success. The title wraps and can be selected. The row fades with the surrounding prose and takes the shared hover fill; it has no action to open. |
| A browser tool call | The transcript's activity row uses `BrowserToolCall` to recognize `cua_repl.js` and `js_reset`, including saved generic MCP calls. It shows a globe, Browser and the supplied title, while keeping the usual running, failed and completed states and expandable call details. |
| A reusable artifact template | `ArtifactTemplateCard` replaces an `artifact-template` directive with its name, a symbol for its artifact kind, a copyable skill mention and Show in Finder when its folder exists. Incomplete directives stay hidden while streaming; malformed directives and quoted examples stay readable. |
| A Mermaid diagram | `TranscriptMermaidBlock` draws a closed `mermaid` fence in the isolated HTML preview web view. It offers Source, copy and Expand, waits for streaming input to finish and keeps source available on failure. Source opens with the shared resize motion. Mermaid 12.4.1 is bundled in `Resources/mermaid-12.4.1.min.js`, from the published npm package, with its MIT license beside it. Rendering uses strict mode, limits input and edges, and blocks network and local file access. Diagrams use `DiagramStyle` and do not animate while replies stream. |
| An explanation kept out of the way | `WhyButton`: a question mark `GlyphButton` that opens the words in a `.popover` panel |
| A section heading | `SectionRule`. In a form, `SectionLabel`. |
| A card on a page's settings rail | `RailCard` (`Layout/SettingsRail.swift`): a name, an optional `RailReading` in caps at its end, and what it holds. `tone: .danger` draws a dashed edge in the deletion colour for an action that cannot be undone. A fact with the action that changes it is a `RailFact`, one per row with a `Hairline` between them. |
| A page name that renames in place | `RenameableTitle` (`Controls/RenameableTitle.swift`): the name as a button that reads "Rename <name>", a pencil that slides in under the pointer, and on a click a field of the same size with an underline that draws itself and a hint for Return and Escape. An empty name shakes and says what to do. Move `editRequest` on to start an edit from elsewhere on the page. The page saves the name, shows a `HeaderNote` with Undo, and sets `sidebarHighlight` so the row glows. |
| A sheet’s heading that can name the thing it makes | `TypedTitle` (`Controls/TypedTitle.swift`): the heading with a faint pencil that darkens under the pointer, and on a click a field of the same size with an underline that draws itself and a short note on what happens when it is left blank. Every keystroke is kept. Return finishes the name and Escape puts back what was there, and the next Return or Escape goes to the sheet. Use it for an optional name instead of a form row. The session header’s title carries the same pencil, `TitlePencil`. |
| A field that takes the keyboard as it appears | `WindowArrival` (`Controls/WindowArrival.swift`) behind the field, setting its focus. `onAppear` can run before the field is in its window, and the focus is then dropped and typing carries on wherever it was. |
| How long something lives once it sits empty | `LifeTimeline` (`Layout/LifeTimeline.swift`): in use, the empty wait and removed, with a NOW marker that moves with `Motion.draw`. It is hidden from assistive tech, so always put the same thing in words beside it. |
| A picture of a project that can be joined by others | `WiredSlots` (`Layout/WiredSlots.swift`): the tile wired to dashed empty slots. |
| A group of settings | `ChoiceBlock` holding a `SettingsCard`, with `SettingsRowDivider` between rows. A page whose fields can hold an entry that cannot be saved sets `SettingsSaveStatus` as a preference, and the sheet's footer says it in place of "Changes save automatically". Give the status an `undo` and the footer offers it as a link until the next change, so taking a change back never depends on a note that has already gone. |
| A row that opens and closes | `DisclosureHeader` |
| A group of rows in a list pane | `ListGroup` (`Controls/ListGroup.swift`): a full-width header `ControlHeight.xl` tall with its chevron in a tile that lights under the pointer, then the rows indented on a guide line that draws down as the group opens (`Motion.draw`) and darkens while the header is under the pointer. Mark the picked row with `.listGroupSelection` so its stretch of the line takes the accent. A scrolling list of groups takes `.fadesWhenMoreBelow` so a cut-off row reads as more to come. |
| The chevron that opens and closes a row that has an owner, such as a project in the sidebar | A button with `DisclosureButtonStyle` (`Controls/DisclosureHover.swift`), a `DisclosureArming` in `@State` fed by `.onPointerMove`, and `.disclosureSlips` on the owner's tile. Give the label the size of the slot from `DisclosureMetrics`. A chevron with no owner, such as a section heading, is a bare `DisclosureChevron` that leans. See Motion for what each part does. |
| Tabs in a header | `HeaderTabDeck`, `HeaderTabToggle`. A tab whose content dot stands for work an agent does, such as Design, passes `working` and the dot breathes while it runs. Pass `actsOutOnHover` for a tab whose glyph is a tool, so it plays its part when the pointer arrives as well as when it is chosen. |
| Buttons in a header | `HeaderRailButton`, `HeaderRailMenuButton`, `HeaderDockSeat`, `HeaderSplitButton`. Give each shortcut its `tool:` so it takes its colour and act. A `HeaderDockSeat` whose panel stands for work says so on the seat: `isWorking` plays the tool's working loop, `needsAttention` lands an amber dot on its corner, and `isDone` puts a tick where the count was. `keeps` puts a small diamond in the tool's colour on the same corner while something the person wrote waits behind the closed panel, and `nudges` makes the glyph play once when something comes back to the seat without a click on it. Pass `status` so a screen reader hears the same. A seat whose word is too short to say what a click will do passes `hint`, and `openHint` for what the hint says while it is open. |
| Where the person is along a few steps or stops | `StepTrack` (`Layout/StepTrack.swift`): a numbered dot and name for each stop, joined by rules. `init(steps:current:)` is the plain form: steps behind wear a tick, the current one is filled, and the rest stay quiet. For more, build it from `StepTrack.Stop`s. A stop is ahead, live, needs you or done. It can carry a `value` behind its name, such as a clock, and a word of `news` in the accent colour for something waiting behind the stop that has not been seen yet, such as Ready. It wears a ring that breathes while it is `busy`, and with `blocked` dims and says why in its hint. Pass `selected` and `select` and every stop that is not blocked is a button that asks for its page. The picked stop stands on a plate that slides to the next pick on `Motion.control`, a stop that completes sends out one ring, and the rule into a stop draws itself across as the stop before it is done. Every stop says its state and its news in words to assistive tech, so it never rests on colour. Each stop wears `StepTrack.Place` as its id, so a track that sits in a scroll view can be scrolled to a stop. Swap the page with `.stepPage(forward:reduceMotion:)`: the old page goes at once and the new one fades in from the side it moves toward, or only fades under Reduce Motion. The New swarm dialog and a swarm's room are the examples, and `SwarmTrack` builds the stops for both. |
| The bottom of a sheet | `SheetFooter`. A reader with its close action in the header sets `showsDismiss` to false. With `primaryLast` the bar ends on its action: the way out first, then the secondary, then the action, for a sheet whose steps lead up to it. A sheet with a `WhyButton` passes `sheetDismissal(puttingAway:then:)` as its `dismiss`, so Escape puts the explanation away before it closes the sheet. |
| Give a page's room to another pane without losing drafts or scroll position | `RetainedPane(hidden:)` keeps the page mounted at its last visible size, clips it out of the layout and disables its controls while hidden. |

**Showing data**

| Need | Use |
| --- | --- |
| A small tag or value | `MonoChip`. A value that can run long sets `truncates` so it loses its middle instead of widening the pane, and shows its full text on hover only when it was cut. |
| One line of words that may run out of room, such as a name or a description in a dense row | `CutLine` (`Layout/DataChips.swift`): cut with a tail, with the full text on hover only when it was cut. It takes the font and colour set on it. |
| An installed version beside an update | `VersionComparison`: the version in use and, when an update is offered, the available version with an arrow between them. Versions use mono type and change with a numeric content transition. Agent update checks sit inside the agent's `SettingsCard`. The app never runs an agent's update: an out-of-date CLI gets an attention badge and a `CopyButton` for the update command, and a warning only for a failed check or an unsupported version. The check button answers immediately; only checks requested by the person animate their results. Update details unfold on demand. |
| A command and its arguments | `CommandChips`: one bordered chip per part. The parts wrap, and a part too long for a line of its own is cut in the middle. |
| Parts that share a row in columns of one width, such as a strip of readings | `EvenColumns` (`Layout/Structure.swift`). Its ideal width is the widest part's times the count: the room the row needs for every part to fit its column whole. To stack each part when the row runs short, keep one set of parts and switch their inner layout with `AnyLayout`. Do not offer two copies to a `ViewThatFits`, since both copies stay alive and share focus, tooltips and matched geometry. Decide from a stable measure, so a changing reading cannot flip the row back and forth on its own. |
| A run of chips or pills that should wrap rather than scroll | `FlowRow` (`Layout/FlowRow.swift`). A part wider than a whole line is offered the line's width, so a truncating part shortens. Pass `lineSpacing` when the gap between lines should differ from the gap between parts. Set beside a label on `.firstTextBaseline`, it lines up with its first line. |
| A small tag the person can take off, such as the LEAD mark on a picked project | `RemovableChip`: the chip with a cross inside it that brightens under the pointer. Give it a `removeLabel` that says what taking it off does. |
| Why a thing needs a look, beside its name | `ReasonBadge` (`Layout/ConcernStrip.swift`): a few words on the wash of their `ConcernTone`. Use the same words wherever the reason is said. |
| How many items of a long list need a look, without scrolling it | `ConcernStrip` (`Layout/ConcernStrip.swift`), pinned between the status band and the list. It shows a count ("3 of 9 need a look") and one chip for each item with its reason, in the item's tone. A chip jumps to its item. While the checks run it shows a spinner and how far they have got, and a green tick with one sentence when nothing is flagged. One failed item turns the count's mark red. A change of count is said aloud. |
| Something offered before it is supported in full | `BetaChip` beside its name. A settings group says it with `ChoiceBlock(badge: "BETA")` and a note on what beta means. |
| Lines added and removed | `DiffPair`. Pass `onWash: true` where it lies on a wash of colour, such as the swarm band. |
| Changed files as bars, to compare their size | `FileBarRow`, one per file, sharing one `scale`. A file left out keeps grey bars; one brought in draws its colour. Pass `nameWidth` for compact previews. |
| Lines added and removed as bars in a list whose names need the room | `DiffBar`: two short bars on a fixed length (`ReviewMetrics.receiptBarWidth`), on a `scale` the rows share. |
| The shape of a whole change at a glance | `ChangeMap` (`Layout/ChangeMap.swift`): one slice per file, as wide as its lines changed, green over red, with a wider gap between groups and a group's name under it when it is wide enough. Hovering a slice names it and clicking opens it. Pass a `focus` to light one group or file and dim the rest, and use `hover` to light the matching row in the list beside it. It draws in left to right with `Motion.draw` through a mask. It is one image to assistive tech and not a tab stop, so the list beside it must carry the same facts. |
| The range a review covers | `ComparisonRange`: the base, HEAD and working tree, or the previous review snapshot. It draws the included range without inventing commit counts. Pass `compact: true` for a 30-point strip with no card, at the head of a card that already names the range. |
| State in a status band | `StatusCaps`, `StatusValue`, `StatusDot`, `StatusRule` |
| How full something is | `Meter` |
| Pages of a list | `CompactPager` takes a `PageWindow` for the filtered list. Use its zero-based range to slice the list and its one-based page for the controls. Show the pager only when there is more than one page. Keep room for a full page of rows and announce the range when it changes. Pass `compact` to use arrows alone on the two end buttons. |
| How far through a short list the person is | `ProgressRing` (`Layout/ProgressRing.swift`): a 14-point ring beside a count such as "3 of 7 viewed". The arc draws round with `Motion.draw`. The words carry the count, so the ring stays out of the accessibility tree. |
| A few readings on one slim line, each with a closer look | A row of cells, each a dot, a name, the reading and a `ChangeFigure`. Resting on a cell opens a `ReadingPeek` (`Layout/StatParts.swift`) above it, as the content of a hanging `Tooltip` with `side: .above`: the name, the reading, how it moved in words ("18% less than yesterday"), and a `Sparkline` that draws itself out from the left. The figures roll with `.numericText` when the reading moves. |
| A commit, read without leaving the place that points at it | `CommitCard` (`Layout/CommitCard.swift`), as the content of a hanging `Tooltip` with `side: .beside` and `interactive: true`. It shows the author on an `AuthorTile`, the day, the time and the age in words (`CommitAge`), the subject and the body, the hash with a `CopyButton`, a `PullRequestMark` when the subject names one, a `DiffPair` and the count of files. Its `Scope` says where it was opened: `.file` adds a strip of the whole file with a segment for each place the commit wrote, and `.lastChange` names the path instead. The foot links to the commit's page and asks the agent why it changed. A subject of `.uncommitted` or `.newFile` shows one sentence and a link to Changes. |
| The author of a commit as a small mark | `AuthorTile`: the author's initials on the colour their name always gets (`Theme.projectTint(for:)`). |
| A run of readings, as a line | `Sparkline`. Pass a long run through `Sparkline.thinned` first, so it keeps its shape at a small size. |
| Evidence in a reply: a chart, a headline number or bars | `TranscriptChartView` (`Features/Sessions`), from a `TranscriptChartSpec`. A line or area chart gives each unit its own lane on one time axis, names its series in a readout strip that also shows the reading under the pointer, and names moments in a rail of flags above the plot. Do not add a floating readout or a second axis. Colours for a mark's tone come from `TranscriptChartSpec.Tone` (`ink`, `wash`, `mark`). |
| A chart block that is not ready | `ChartArrivingCard` while it is being written, `ChartMissingCard` when it could not be read or came back empty. Each offers the ask that gets the chart. |
| How busy a log was, above its lines | `LogRhythmStrip` with a `LogRhythm`: stacked bars by level. Pointing at a bar lights its lines and the other way round. Only for a whole query result, never for lines someone picked. |
| A small fact in a grid of them | `StatFact`: label, reading, and an optional line saying what it means; pass `icon:` to lead with an `IconBadge` |
| One thing's share of a whole, beside others | `ShareBarRow`, one per thing, sharing one `scale`. The bar draws out with `Motion.draw` when the row arrives. |
| A count by weekday and hour | `HeatGrid`: hovering a cell says what it holds on the line under the grid, with a less-to-more key beside it |
| What a number measures, as a mark | `IconBadge`: a symbol on a soft square (or `round: true` circle) of the reading's own colour |
| How a number moved, beside the number | `ChangeFigure`: a small coloured figure with an arrow, green when the move is the good way and amber when not (`lowerIsBetter` for waits and costs). `ChangeFigure.words` says the move as "18% more" or "18% less". |
| A record worth celebrating | `RecordBadge`: an `IconBadge` on a round, the caps label, the reading, and a line under it, on a faint wash of its colour |
| A whole split into a few parts along one line | `ShareStrip`: one segmented bar with a key under it; pass the rest as an "Other" part in `Theme.dotOff` |
| A whole split into a few parts, as a ring | `ShareDonut`: the parts round a ring with the leading share in the middle and a key beside it |
| A note set apart inside a card, such as a tip | `.washSurface(tint:)`: a faint wash of the note's colour with an edge in the same colour |
| Content that is still being read, where it will be | `GhostBar` (`Layout/GhostBar.swift`): a bar in `Theme.border`, or `Theme.field` with `soft: true` for the second line of a pair. It fills its width unless given one from `LoadingMetrics`, and a control's ghost takes the control's height and corner. Pass each bar its `step` down the block, so the bars breathe one after another. Draw ghosts only once the read has run for `Motion.waitNoticed`, take them away at once when the answer lands, and hide them from assistive tech: the words beside them say what is being read. |
| Work the person is waiting on, with how far it has got | `ProgressCard`: a `LoopSpinner`, a title, a sentence and a `Meter` with "120 of 412 sessions". On its own in an empty pane for a first load; `compact: true` for a tinted strip over content already on screen while more arrives. |
| Run model, effort and permissions | `ModelPill`, `EffortMeter`, `EffortPill`, `ShieldPill` and `TrustTone` in `Controls/RunSettingsPills.swift`. `ModelPill` leads with the picked model's own mark, from `ModelChoice.symbol(of:)`, which swaps in place when the pick changes. The model's menu is a `TileMenu`. A pill with nothing to open is `.disabled`: `BarPill` dims it, eases the change on `Motion.control` and drops its hover, and `EffortPill` hides its chevron. A pill's words roll through `RollingText` when they change. Pass `form: true` to the pills for a full-width, 36-point form control; their default stays compact for composer bars. A control held while a turn runs passes `locked: true` and shows `LockChevron`, which swaps the chevron for a clock in place. When the hold ends, `.unlockWave(_:index:)` lifts each control in turn and crosses it once with a brand sweep. A `ShieldPill` that states a rule the person cannot change from where it stands, such as Told to only read during a diagnosis, passes `standing: true`: it has no chevron and opens nothing, and a tooltip says where the rule ends. A Design session's ambition is drawn by `AmbitionStroke`: one brush stroke that gets heavier with each level, thin, full, then full with a spark. A new level sweeps it in on `Motion.draw`. Menu rows lead with the same stroke through `MenuEntry.item(stroke:)`. |
| A project's mark | `ProjectDot`, `ProjectTileView` |
| A workspace's mark | `ProjectTileView(stacked: true)`: a second tile peeks out behind. Pass `ghostBack: true` while the workspace holds no member, and the tile behind is a dashed outline in the workspace colour. It fills on `Motion.pop` when the first member lands. `SidebarIdentityTile` and `Dialog.Impact.Subject(empty:)` pass it on. |
| The person and one agent, for work with no project | `AgentPair` (`Layout/AgentPair.swift`): a `PersonTile` in the leaf `userMessage` fill, a dashed wire, and the agent's `MemberTile`. A comet runs along the wire once on arrival and again while the pointer rests on the pair. Pass `menu:` to make the agent's seat open an `.appMenu`, and `framed: false` to leave out the dashed slot round it. Under Reduce Motion the wire holds still. |
| The projects of one session, in the room of a few letters | `ProjectLineup`: small tiles tucked under one another, lead first. Pass the `surface` it sits on. A tile that joins lands with `Motion.pop`, and `landing` sends rings out from the newest one. |
| A tile that keeps time, such as a workspace that removes itself | `TileRing` in the tile's `.background`: a dashed ghost of the tile's edge, and a solid arc over it for the `share` of the wait that is left. The arc starts at the top and drains back toward it. With no `share` only the ghost is drawn. Pass `ghost: false` and a `landing` when it closes for good. A stacked tile under it takes `ProjectTileBack.ringedShift`, so the pile stays inside the ring. Say the time in words too, since the ring is a drawing. |
| Something running | `RunningDot` |
| One member of a team as a small mark, such as a tile on its coordinator's sidebar card | `MemberTile` (`Layout/Formation.swift`): a tile in the agent's colour with a dot on its corner for what the member is doing. The shape carries the role: the lead is the large tile with the swarm mark, a worker is a square with its letters, and the one that checks the others is round with a tick. A working member's tile breathes while its dot stays solid. A tile smaller than `SwarmMetrics.tile` takes a smaller dot. Pass `surface:` the solid colour the tile sits on, since the ring round the dot is cut from it, and `breathDelay:` to make a row of tiles breathe in a wave. The tile that is picked or open wears a `MemberPick` laid over it: an accent ring a gap away. Sizes come from `SwarmMetrics`. |
| A member's face in a line of text or a row | `BobbleHead` (`Layout/Bobblehead.swift`): the member's bot as a round head with its hat and light. The hat carries the role, so it never rests on colour: a crown for the lead, a hard hat for a worker, a peaked cap for the one that checks. The light on the hat is the state light. Always write the state beside it as well. Take its `standing` and `role` from `MemberTile`. One plain drawing, so it is cheap in a long list and can be scaled or flown. Widths come from `SwarmMetrics`. `.headActs(hops:shakes:bobbles:drops:)` makes it hop, shake or bobble once each time a count goes up, and drop into place when it first shows. A bobble is for a head that has just been set down after a `HeadFlight`: it rocks on its neck and sends out one ring in `ring`. Under Reduce Motion it stands still. |
| A place held for a member who has not been picked yet | `GhostHead` (`Layout/Bobblehead.swift`): a dashed ring in the agent's colour with a faint hat for the role and an optional mark, such as a question mark where the count is not known. |
| A post on a swarm's board | `SwarmPostRow` (`Features/Swarm/SwarmBoard.swift`): a quiet card that wears its author. The author's `BobbleHead` leads it, the card is filled with a faint wash of the author's colour through `Theme.wash`, and a rail of the full colour runs down its leading edge, the same colour as the post's node and lane. The head and the written name say who wrote it, so it never rests on colour. Its quieter words take `Theme.secondaryTextOnWash`. Under the pointer the wash deepens and the rail widens on `Motion.hover`. When a post lands the card slides in, the rail draws from the top on `Motion.draw` and a wash of the colour fades off it. Under Reduce Motion it is simply there. Something that happened to the team stays a bare line with no surface, so it is not taken for a post. Strengths and sizes come from `SwarmMetrics`. |
| A swarm's team, over its thread | `SwarmBandHost` holds `SwarmBand` at the top of the swarm's room, or below the tabs in a member's own chat, on `SwarmBandFloor` and `SwarmBandEdges`, and stands the New swarm dialog (`SwarmWizardHost`) over the chat while a swarm is set up. The dialog is a card on `Theme.scrim` with `.dialogBackdrop` and `.dialogCard`, at `SwarmCanvasMetrics.wizardWidth` by `wizardHeight` while the pane has room. Its header holds the swarm's mark, the four stops of the swarm's `StepTrack` (Brief and Team open, Run and Handover ahead) and a close glyph. It shows one step at a time (brief, team) over a `SheetFooter` with Cancel, Back, and Next or Start. The brief step is one field that fills the card, with its files and word count at its foot, and the footer says where the swarm starts from. The team step pins `SwarmPlan` under the header: a lane for each member and the stages Brief, Split, Work, Check, Merge and Hand back to chat, drawn dashed with `WeaveStroke` and ended with `SwarmEnding`, the same marks a finished run wears. It redraws as the team changes, draws a team the coordinator sizes as a bundle on one lane, scrolls past five lanes, and its dashes flow while the worktree is prepared. Start grows an empty card out to the pane as the room arrives under it (`SwarmWizardGrowth`), which is a change of frame and not a scale. Under Reduce Motion the room is simply there. The team step lists the team as a roster: one row for each role, with how many there are and which agent they run on in the same column in every row. A control that does not apply, such as the verifier's agent while the verifier is off, stays in place dimmed. Under `SwarmCanvasMetrics.compact` each row sets its controls under its name. Next is off while the brief is blank, and a click on it or on the Team stop shakes the brief. Cancel, the close glyph and Escape keep the draft. The running band shows the task, counts, Team and Board. The coordinator's actions menu holds Stop turns and End swarm. The Swarm button in the dock tucks the band away. The tucked line keeps the working count, pending questions, Team and Board. A finished swarm shows a check, branch count, commits and `DiffPair`. Its result opens the receipt on the board. End swarm is visible on the expanded result. |
| Members in the swarm band | `SwarmBandLayout` shows one row of up to six `SwarmBandSeat` buttons when each has room for a `BobbleHead`, a name and a status. A post travels between visible heads with `PostFlight`. A larger team uses the summary alone. `SwarmTeam` opens from Team at every size and lists everyone by state, with questions first. A member card points to its head or to Team. It links back to Team and to any question the member has asked. A question opens under the head or the amber count. These panels float over the chat. |
| Moving between a session's chat and the swarms it owns | `SwarmRail` (`Layout/SwarmRail.swift`): a row of stops under the tabs. One `SwarmStop` for the chat, one for each swarm with its mark, name and `SwarmStandingLabel`, then New swarm and a glyph that tucks the rail. Its trailing slot holds the open swarm's tools, and hands them a `RailToolSize` to say how many of them have room. They fold in ahead of the tuck glyph when a swarm's stop is picked and fold away on the chat's stop. The tools give way before the stops do: the rail tries every size of the tools with the stops at their roomiest, and only then steps the stops down. The layouts are measured out of sight and one row is drawn from the pick, so a change of size is seen: a group of tools that gives way folds out on `Motion.leave`, the more menu fades in where the deleting command stood, and a group that returns comes back on `Motion.reveal`. Under Reduce Motion the row changes at once. An olive plate slides under the picked stop on `Motion.control`, or cuts across under Reduce Motion. It has four densities and takes the first that fits: every stop with its name and state in words, words only on the picked stop, shorter names, and last a mark and a dot for each stop with a name only on the picked one. The last drops the key hint, turns New swarm into a plus and lets the name shrink, so the rail fits any width. A long name is cut with a tail and never wraps. The stops are a tab list: the arrow keys and `[` `]` move along them while the rail has focus, and Option-Command-Left and Right step from anywhere on the page. New swarm is off, with the reason in its tooltip, once the session owns five. |
| The tools of the thing a rail has open | A `RailToolStrip` of `RailToolSeat`s for what opens a view, then `RailToolGlyph`s for what acts at once, such as a copy (`Controls/RailTools.swift`). The strip is a tinted track, so the shape says which ones open something. A seat rests grey, takes the rail's tint under the pointer or keyboard focus, and while its view is open rises to a card, grows to show its word and wears the accent. A glyph with `done` shows a tick in place of its symbol. With `blocked` it dims, ignores a click and says why in its hint. A command that deletes passes `tint: .deletion` and `marked: true`, which keeps it red at rest, and stands a wider gap away from the command beside it. Every seat and glyph has a name for assistive tech and a gliding hint, and plays its symbol once when the pointer comes to it and on a click. Put `.railWash()` on the row, as `SwarmRail` does for its slot, and one wash floods in and slides from tool to tool. `RailToolSize` has three steps: `.all` with no more menu, `.views` with the copies and the deleting command behind an ellipsis `GlyphButton` in that command's place, and `.menu` with only the main command and the menu. The menu rows wear the glyphs the tools wear. Left and Right walk the tools. Sizes come from `RailToolMetrics`. |
| A panel hung from a control, with the window still in use behind it | Give the panel `.clickAway(zone) { close }` and the control `.clickAwayMember(zone)`, sharing one `ClickAwayZone` (`Controls/RailTools.swift`). A press outside both closes the panel and still lands on what was under it, since nothing is laid over the window. Skip the close while a menu or dialog is open. A swarm room's views use it: they hang under the rail at its trailing end, as tall as what they hold, arrive with `.popover` and swap with `.stepPage` from the side the new tool lies on. |
| A swarm's state in a few words | `SwarmStanding`: the words and a tone (quiet, working, needs you, finished). `SwarmStandingLabel` draws it with a dot, and the words always say the state, so it never rests on colour. Build it with `SwarmRunSummary.standing()`, so the stop, the band of the room, the sidebar line and the chat marker cannot disagree. A swarm a session owns says Ready to hand back, Handing back and Handed back once its team is done. |
| The place in a chat where a swarm was started | `SwarmMarker` (`Layout/SwarmRail.swift`): one quiet line with the swarm mark, the name and its `SwarmStandingLabel`, between two rules. A click opens the room. A swarm that has ended keeps its line, which then says so and opens nothing. Nothing else of a swarm is drawn in the chat. |
| A swarm's room | `SwarmRoom` leads with `SwarmTrackBand`: the swarm's `StepTrack`, then a sentence and the one main action at its far end, which is Stop, Resume, Hand back to chat or View in chat as the swarm stands. The sentence says what the action will do, and is cut short before it is dropped. A band too narrow for the whole track scrolls it and keeps the open page's stop in view. Under the band the timeline stays over one page for each stop, swapped with `.stepPage`: `SwarmBriefPage`, `SwarmTeamPage`, Activity and `SwarmHandover`. `SwarmPlayback.page(for:)` picks the page. It follows the swarm, the run and then the handover, until the person picks a stop, and Escape steps back to it. A page is built on `SwarmPageFrame`, which scrolls, keeps a readable width and hands its content a `SwarmPageFit`, and on `SwarmPageCard`, which the brief and the report both wear. In a room the trunk starts at `SwarmStartHub`, and once the team is done it runs on to `SwarmEnding`: the merge node, a stub and the chat hub. The stub is dashed until the result is handed back. Then a dot runs along it, the hub fills and the room cheers once. The replay glyph beside the clock draws the finished weave again, or says how the swarm ended under Reduce Motion. The `FloatingConversation` for the coordinator floats over every page and waits as its tab on the pages that are read. Evidence opens in the app's dialog with a focus boundary. The rail keeps File changes, Board history, the copies and End swarm on every page. View in chat opens the delivered `SwarmHandoffLine`. Rooms swap with `.stepPage` and keep the chat in a `RetainedPane`. |
| The swarms a session owns, on its sidebar card | `SidebarSwarmLines` (`App/Navigation/SidebarCrew.swift`): one `SidebarCrew` line for each swarm, given a `name` and a `standing`, with smaller tiles at the far end. It shows `SwarmMetrics.cardLines` lines and folds the rest into a `SwarmMoreRow`, which counts them and turns amber while one of them waits on the person. The line of the open swarm wears the olive plate and rail. A click on a line opens that swarm's room, and a row answers the pointer with `.hoverFill`. |
| Swarm motion | The New swarm card arrives on `Motion.arrive` and leaves on `Motion.leave`, and each step swaps in with `.stepPage`. The floor opens from the Swarm button and the rail draws down. The row folds away when tucked or when it no longer fits. Closing the dialog with a brief written keeps it, and the Swarm button plays once and wears a diamond. Ending the swarm plays `SmokeAway`. Reduce Motion skips the flights and smoke. |
| How one line of a case stands, as a small mark | `CaseMark` (`Layout/CaseBoard.swift`): open, checking, settled, ruled out, wants a look or off. The shape carries the state, so it never rests on colour: an empty ring, a ring that breathes, a filled disc with a tick, a ring with a dash, a ring with a dot, a dashed ring. Pass `held: true` while the work behind a checking mark is paused and the ring stands still. Always write the state in words beside it. |
| How a run ended, and the one thing to do next | `CaseEndingCard` (`Layout/CaseBoard.swift`): a card at the top of a case board, shown only while nothing is running. It takes a `CaseEndingTone` (found, needs you, failed or quiet), a mark, the content and a column of actions: one filled button for the way on and at most one `InlineLink` under it. The tone sets the rail, wash and edge, and the mark and the words carry the same meaning, so it never rests on colour. It is a labelled region for assistive tech, and its actions keep their column when the card is narrow. Never scale the card or its buttons. A card that lands is put in with `.unfold`, and the filled button takes one `.jumpRing` when the ending is news to the person. |
| The same ending once it has been acted on | `CaseEndingRow`: the card folded to one row, with a small mark, a label, one line of what was found and a chevron. The whole row is one button, named by that line, and answers the pointer with `.hoverFill`. |
| The mark on an ending | `CaseEndingMark`: a scalloped seal with a tick for an answer that was found, or a symbol on a toned disc for every other ending. Pass a `landing` count and it plays once for each new count: the edge draws round, the fill lands and the tick draws, with one ring after. It may scale as it lands, never from zero. Under Reduce Motion it is simply there. |
| One fact on an ending card | `CaseEndingFact`: a small mark and a short line, laid out in a `FlowRow` so the facts wrap on a narrow card. |
| How sure a finding is | `SureMeter`: three small bars, one lit for low and all three for high, always with the level written beside it. Pass `landing` and the bars grow in one after another. |
| One thing an agent takes with it, such as a server or a skill, with its state | `KitStatusRow`: a `CaseMark`, the name, the state in words and, at the far end, the one step that puts it right, such as Sign in. The words take the attention colour when the row wants a look. A row that is switched off stays on screen with a dashed mark, so nothing the person could turn on is hidden. |
| A suspicion being checked, with where it stands and why | `LeadCard`: the standing in caps beside its `CaseMark` (checking, supported, ruled out, or not filed for findings under no lead), the title, one line of why, and a count of the evidence under it. It is a button: the picked card wears the accent rail and border, and a card under the pointer takes a fill. A ruled-out card is quieter and keeps its why, since a lead that was dropped is part of the answer. Pass `held` while nothing is running, so a checking card does not breathe. |
| A piece of evidence as one line | `EvidenceStub`: its number, the kind's symbol, the title, the reading in a sentence and a small thumbnail of its shape. Use it wherever evidence is listed and only one piece is drawn in full: the picked stub is filled and shows a chevron, and the full drawing goes under the list. `EvidenceStubWaiting` is the line for a piece that is being fetched: a spinner, what is being read and from where. |
| What happened and when, on one line of time | `IncidentTimeline`: named moments as flags, the main readings as lanes with their peak, a numbered mark for each piece of evidence and an axis. Marks that share a moment are nudged apart so none hides another, and a mark outside the picked group goes quiet. Give it `ask` and dragging across it shades a stretch and offers one button to ask about that stretch. Pass the same `clock` the charts around it use, so a time reads the same everywhere. It draws only what it is given and fetches nothing. |
| A swarm's history at a glance | `SwarmRecordStrip` (`Features/Swarm/SwarmRecord.swift`): the timeline below the board header, drawn from a `SwarmRecord`. One tick for each post in its author's colour, a taller red one for a problem, a taller green one for a sign-off, and a green diamond for a merge, placed along a line from the start to now. Height and shape say the kind, so it never rests on colour. Each tick is a labelled button with a `FocusRingStroke`: pointing at it or giving it focus shows what it stands for, and a click scrolls to that line. A new tick drops in on `Motion.pop`. |
| Work that is finished, celebrated once | `Confetti(origin:)` (`Motion/Confetti.swift`): one burst thrown up from a point, on `Motion.confetti`. Give it a new `.id` for each burst and leave it out under Reduce Motion. |
| The swarm's mark, standing still | `SwarmMark`: plain SwiftUI, so it can sit on a tile that is scaled or flown. `RailGlyph(tool: .swarm)` draws the same mark where it has to move. |
| A pull request and its state | `PullRequestMark` (`Layout/PullRequestMarks.swift`): GitHub's pull, draft, merged and closed marks, in the state's ink. `PullRequestLight` is the state as one dot, the size of a session's light, and an empty ring while the state is not known. Take the colours and the mark from `PullRequestTone`. |
| A keyboard key | `Keycap` |
| A key the person may have changed | `KeyCombo.label`, `.compactLabel` or `.parts`, read from `keyBindings` |
| JSON | `RawJSONView` |
| The end of a long text the machine made, such as a transcript | `TailBlock` (`Layout/TailBlock.swift`): the last lines sit at the bottom of the room it is given and the ones above fade out. Read only. Pass `isHeading` to draw the lines that name a speaker stronger, and a `label` for assistive tech, since the lines are only a sample. |
| A text view that holds code | Call `turnOffProseHelpers()` and paint it with `paintCode`, both in `CodeTextView.swift` |

**Over the window**

| Need | Use |
| --- | --- |
| Tell or ask the person something | `Dialog.notice`, `Dialog.confirm`, shown through `DialogPresenter` |
| Confirm a deletion | `Dialog.impact`: a row for each thing that goes, a row for each thing that stays, and a warning for anything that cannot be restored |
| Confirm a step that changes what is allowed but deletes nothing, such as letting an agent that was told to only read edit files | `Dialog.impact` with `kind: .primary`, so the action is the green main action and not the destructive one. A row for something that changes gives its own `icon` and is drawn in the attention colour, and the tick rows still say what stays. |
| The same goes-and-stays rows inside a dialog that draws itself | `ImpactRowView` (`Controls/Dialog.swift`), one per row, with `start:` to stagger their arrival. A row with `plain: true` neither goes nor stays: it wears a quiet dash, for a fact about what is not there. |
| Say what an action already did, with a way back | `Dialog.receipt` (`Controls/ReceiptDialog.swift`): the impact card with a deck on top showing the group and the new member landing in it, a plus row for what came in, tick rows for what stays, an optional choice, and Undo in the footer. Return, Escape and a click outside all close it, since the action is already done. Use it for a cheap action that is fully undone, instead of asking first. |
| A right-click menu | `.appContextMenu` |
| A choice inside a menu that would crowd it | `MenuEntry.submenu(_:icon:detail:_:)`: a row with a chevron that opens a second card beside it, under the pointer, on a click or on the right arrow key. It slides 6 points out of the menu and leaves faster. Left arrow or Escape closes it, and a pick closes both. Only plain rows, notes, headings and separators go in it. |
| A hint on hover | `.appTooltip`. A `Tooltip` with rows can end with a `footnote`: a glyph and one sentence about the thing's state. A hanging tooltip (`Tooltip.Hanging`) carries a card of its own instead of rows, on a `side`: `.above` or `.below` its anchor, or `.beside` it, where the card opens to the trailing side and swaps to the leading side when there is no room. Set `interactive: true` when the card holds buttons: the pointer can then move from the anchor into the card, and a click inside it does not close it. |
| A click that did its work outside the window | `HeaderNote`, shown for a moment by a `TransientNote`. The view holds one in `@State`, calls `show(_:icon:)` on the click and draws it with `.headerNote(_:alignment:top:trailing:)`. A second note takes the place of the first. Pass a `duration` only when the note must stay shorter or longer than usual, or `staysFor:` to `show` for one note. A note that reports a saved change can carry a way back: pass `action:` a `HeaderNote.Action` such as Undo, and the note draws it as a button for as long as it shows. Give such a note a few seconds with `staysFor:`, and call `dismiss()` once the way back is taken. |
| Mark what a floating card is about | `.subjectRail(_:)`: a line drawn down the leading edge of the thing while the card is open |
| Mark what the actions under the pointer cover, on a page of many parts | `.subjectReachRail()` on the page, inside its scroll view, and `.subjectReach(_:wide:)` on each part (`Layout/SubjectRail.swift`). One line per page stands in the leading gutter, the same line as `.subjectRail`. Pass the tone while the part is pointed at or focused: `.quiet` (grey) over the part, `.accent` on an action, `.done` (the green of an addition) once the action has taken it. `wide: true` is for an action that takes the whole the part belongs to, marked with `.subjectReachWhole()`, and the line grows to span it. Mark a bubble that is narrower than its row with `.subjectReachBody()`. Of two nested parts the inner one is marked. The line draws from the top on `Motion.draw`, slides and resizes to the next part on `Motion.control` when the pointer gets there within `Motion.railHandoff`, and leaves on `Motion.leave`. Pass `paused:` while a card is open on the page and marks its own subject. Under Reduce Motion the line fades in whole and never draws, slides or resizes. |
| A conversation that floats over what it is about | `FloatingConversation` (`Layout/FloatingConversation.swift`): one surface at the bottom centre of a workspace, as a small tab, a folded panel that hugs its transcript and composer, or the whole workspace. The caller fills the transcript, the footer and the tab's line, and owns the two size flags. Sizes and insets come from `FloatingConversationLayout`. A press outside puts it away as the tab and still lands where it was aimed, a press on the folded transcript opens it, and Escape steps back one size. A corner button swaps folded and whole. The tab must say the state in words, never by its ring alone. While no turn runs the tab says Done, unless the caller hands it a `FloatingConversationLayout.RestingLine`: its own words for how things stand and a tone (quiet, needs you or failed) that sets the ink and the ring. The words roll over when they change. A caller can also pass a jump to one message, which the transcript scrolls to and rings once. Pad a list under it by `minimizedListGutter`. The Design tab, the app preview and the swarm room all use it. |
| Keep keyboard focus inside a floating surface | `.focusBoundary(active:)`: contains Tab and Shift-Tab in the surface and restores focus on dismissal. Pause it while a child menu or dialog is open. |

The system file chooser (`NSOpenPanel`, `NSSavePanel`) is the only native surface allowed. Never use `NSAlert`, `.alert`, `.confirmationDialog`, `.contextMenu`, `Menu`, `Picker`, the built-in button and toggle styles, or `.textFieldStyle(.roundedBorder)`.

**Message boards** (`Layout/BoardParts.swift`, `Layout/HourChart.swift`)

Sizes come from `BoardMetrics`.

| Need | Use |
| --- | --- |
| A card that stands for a setting or a tool | `SymbolTile`: a symbol on a rounded tile of one tint. `BoardTile` is drawn with it. |
| A board wherever it is named | `BoardTile`: the board glyph on a tile of the board colour. Pass `tint:` the project's colour for a board that belongs to one project. `Dialog.Impact.Subject` takes `kind: .board` to draw it at the top of a dialog. |
| The person, in a row that says who did something | `PersonTile` (`Layout/AgentPair.swift`) with a small `side` |
| How much is on a board, in one chip | `BoardCountChip`: NO MESSAGES in grey, or the count lit green. |
| How long a message has left | `ExpiryReading`: "expires in 4:12", counting down, or "no expiry" for one that stays until it is removed. Pass `warns: true` in the last minute and the clock turns amber. |
| How much of a message's time is gone, as a line | `ExpiryBar`: a thin bar along the foot of a plate, as long as the share of time left. It turns amber for the last `BoardMetrics.lastStretch` seconds. A message with no expiry draws none. Step it from the page's own clock, read a few times a minute and once more at the moment a message enters its last minute. |
| A message as a plate in a list of boards | `BoardMessagePlate` (`Features/Boards/BoardShared.swift`): a `BoardMessageLine` on a wash of its author's colour. Pass `now:` to add the `ExpiryBar`. A board's card or row shows up to `BoardMetrics.platesShown` plates, since several jobs can run at once, and folds the rest. Pass `lines: 1` when more than one shows. |
| The commands of a board, wherever its menu opens | `BoardActions.menu` (`Features/Boards/BoardActions.swift`). The list of boards and the board's own page both build their More menu from it, so the two never differ. A board that cannot be deleted gets Turn off or Turn on in place of Delete. |
| Making a board for a thing the person named | `NewBoardDialog.show(preset:)` opens the dialog with that `MessageBoardPreset` picked. |
| The last hour of a board, a lane for each author | `HourLanes`: a bar for as long as each message was up, paler for one that ran out of time instead of being removed, and a NOW line. Pointing at a bar dims the others and hands back its key through `lit`, so a list beside the chart can light the matching row. Bars draw out from their start the first time they show. |
| The same hour in one thin line | `HourTrack`, for a place too small for lanes, such as the sidebar |

Both charts take `HourSpan`s and an `HourWindow`. Read the time for the window a few times a minute. Do not drive it from a clock that ticks every second.

## Keys

Every key the app answers is listed once in `AppCommand` (`Features/Settings/KeyBindings.swift`), with what it does, the key it starts with, and where it works. The Keyboard page in Settings is built from that list, and the person can move any key marked `canChange`.

- Bind a key the person can change with `.appShortcut(.command)` on a hidden button, `.keyMonitor(_:follows:)` on a `WindowKeyMonitor`, or `handler.pressed(.command, event)` inside a `WindowKeyHandler`. Never write that key itself in a view.
- Write a key in a hint or a tooltip from `keyBindings`: `keys(for:)` for the key, `tooltip(_:for:)` for "Name (⌘K)". A key can be taken away, so the hint must hide when there is none.
- Give a key the scope it really has. `.window` keys are live everywhere. A `.pane` key is live in one area, and `firstClaim` says it is caught by a monitor or a handler, so it is asked before the window's own keys and may share one. A key bound to a SwiftUI button has no first claim. The Keyboard page uses the scope to refuse a key that would clash.
- Keys that follow a convention stay fixed: Escape, Return, Tab, the arrows, single letters that only work while nothing is typed, and the standard editing keys. They are still listed, and are still written where they are bound.
- A new key goes into `AppCommand` first, or nothing on screen will say it exists.

## States

Every view should have an answer for each of these.

| State | How it shows |
| --- | --- |
| Empty | `PaneMessage`: an icon, a title, a line that says why, and the way out if there is one. Pass `mark:` in place of `icon:` when the mark acts something out, such as a `PaintingBrush`. |
| Working | A `LayerLoop` spinner or a `RunningDot`. Keep what was there on screen while new data loads. Before the first answer, hold the layout with `GhostBar`s and never show a count, a zero or an empty state that no read has given. |
| Failed | `.warningCard()` for one card, `WarningStrip` for the whole screen. Say what went wrong and offer the fix. |
| Hover | `.hoverLift` or `.hoverFill`. |
| Selected | The accent colour: a tint, a line or a tick. |
| Disabled | `.disabled(true)`. The shared controls dim themselves. |
| Keyboard focus | `FocusRingStroke` for a control that tracks focus, or `.controlFocusRing()` to track it and draw the ring together. |

## Before you call it done

- No raw sizes, heights, colours, corners or timings in the view.
- Every part that has a shared version uses it.
- It lines up with the screen around it: same inset, same header height, same type roles.
- It has all its states: empty, working, failed, hover, disabled.
- It moves when it arrives, leaves and is clicked, and stands still under Reduce Motion.
- It reads well in light and dark mode.
- You looked at it in the running app.

## Older code

Some screens were built before these steps had names, and still hold raw numbers. When you touch such a view, move what you touch onto the steps. A value that falls between two steps goes to the nearer one.
