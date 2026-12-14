import SwiftUI

// The fixed steps the interface is built from: type, space, corners and depth. Colour
// lives in `Theme` and timing in `Motion`. A view picks a step by what the thing is, not
// by a number, so two screens built apart still land on the same sizes.
// docs/design-system.md says which step is for what.

// MARK: - Type

// One role per kind of text. A role fixes the size and the face. Weight is the one thing
// a caller may change, with `.weight(.semibold)` for a name or a label.
enum Typography {
    // Whole points only. Half a point is too small a step to read as a choice, so it
    // only ever reads as two labels that do not quite match.
    enum Size {
        static let micro: CGFloat = 10
        static let caption: CGFloat = 11
        static let detail: CGFloat = 12
        static let body: CGFloat = 13
        static let wordmark: CGFloat = 15
        static let title: CGFloat = 17
        static let display: CGFloat = 22
        static let figure: CGFloat = 34
    }

    // The name of a whole screen.
    static let display = Font.serif(Size.display)
    // The name of a pane, a sheet, a card or an empty state.
    static let title = Font.serif(Size.title)

    // Text that is read: a sentence, a row's name, a field's value.
    static let body = Font.system(size: Size.body)
    // The sentence under a name, and anything else that explains.
    static let detail = Font.system(size: Size.detail)
    // The words on a control.
    static let label = Font.system(size: Size.detail, weight: .semibold)
    // A fact beside the main text: a time, a count, a hint.
    static let caption = Font.system(size: Size.caption)
    // A badge or a count on a mark.
    static let micro = Font.system(size: Size.micro, weight: .semibold)

    // Code and command lines.
    static let code = Font.mono(Size.detail)
    // A value the machine made: a path, a branch, an id.
    static let data = Font.mono(Size.caption)
    // Mono capitals that name a state or a kind. Set with `capsText()`, which also
    // spaces the letters.
    static let caps = Font.mono(Size.micro, .semibold)
    static let capsKerning: CGFloat = 0.6
    static let wordmarkKerning: CGFloat = -0.55
}

extension View {
    func capsText() -> some View {
        font(Typography.caps).kerning(Typography.capsKerning)
    }
}

// The brand lockup keeps its artwork and text metrics independent of control sizing.
enum BrandMetrics {
    static let barHeight: CGFloat = 68
    static let drawingSide: CGFloat = 41
    static let layoutSide: CGFloat = 33
    static let ownerSize: CGFloat = 9
    static let nameGap: CGFloat = 1
}

// MARK: - Space

// Gaps and padding. The steps are far enough apart to be told from each other, which is
// what stops a screen from collecting 7s, 9s and 11s that all mean "about 8".
enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 6
    static let md: CGFloat = 8
    static let lg: CGFloat = 12
    static let xl: CGFloat = 16
    static let xxl: CGFloat = 20
    static let xxxl: CGFloat = 24

    // From the edge of a pane, a band or a sheet to what it holds. Shared, so a header,
    // the content under it and the footer that closes it all start on one line.
    static let pane = xxl
    // From the edge of a card to what it holds.
    static let card = lg
}

// MARK: - Shape

// Corners, by what the thing is. A shape inside another takes a smaller step than the
// one around it, so the two curves stay parallel.
enum Radius {
    // A chip, a badge, a keycap.
    static let tag: CGFloat = 4
    // A control or a row drawn inside another surface, such as a line in a menu.
    static let inset: CGFloat = 6
    // A button, a field, a row in a list.
    static let control: CGFloat = 8
    // A card.
    static let card: CGFloat = 10
    // Anything that floats over the window: a menu, a popover, a dialog.
    static let floating: CGFloat = 12
}

// MARK: - Control height

// How tall a button, a field or a dropdown stands. Controls that share a row share a
// step, so their edges line up without anyone measuring.
enum ControlHeight {
    // A glyph button tucked into a line of text or a dense row.
    static let xs: CGFloat = 20
    // A control inside a row, a chip line or a card's own header.
    static let sm: CGFloat = 24
    // A control in a header band or beside a field.
    static let md: CGFloat = 28
    // The standard: a sheet footer, a form, a button standing on its own.
    static let lg: CGFloat = 32
    // The one action an empty pane or a whole form is there to offer.
    static let xl: CGFloat = 36
}

// MARK: - Transcript

enum ActivityMetrics {
    static let verbWidth: CGFloat = 40
}

enum DiagramMetrics {
    static let initialHeight: CGFloat = 180
    static let minimumHeight: CGFloat = 96
    static let maximumHeight: CGFloat = 560
    static let expandedHeight: CGFloat = 720
    static let expandedWidth: CGFloat = 960
}

// The sizes a chart in a reply is built from. A chart is drawn by hand, so its lanes,
// rail and marks take their sizes from here the way a form takes its from `FormMetrics`.
enum ChartMetrics {
    // The first lane holds the series the finding is about, so it stands tallest. Each
    // lane after it is a strip of context.
    static let leadLaneHeight: CGFloat = 172
    static let laneHeight: CGFloat = 76
    static let laneGap: CGFloat = 24
    // The room above the plot where moments are named, two rows of flags deep.
    static let railHeight: CGFloat = 46
    static let flagRows = 2
    static let flagHeight: CGFloat = 18
    static let flagStep: CGFloat = 22
    static let flagGap: CGFloat = 4
    static let flagEdge: CGFloat = 2
    // With no moments to name, the rail only holds the unit over the first lane.
    static let unitRoom: CGFloat = 18
    static let axisHeight: CGFloat = 24
    static let axisWidth: CGFloat = 40
    static let trailingInset: CGFloat = Space.lg
    // One mark of the time axis for about this much width.
    static let tickSpacing: CGFloat = 88

    static let lineWidth: CGFloat = 2
    static let sparkLineWidth: CGFloat = 1.75
    static let endDot: CGFloat = 3.5
    static let hoverDot: CGFloat = 4.5
    static let keyWidth: CGFloat = 14
    static let keyHeight: CGFloat = 3
    // How far a series fades while another one is pointed at in the strip.
    static let dimmed: Double = 0.16
    // The longest a series name may run in the strip before it is cut in the middle.
    static let nameWidth: CGFloat = 220

    static let barHeight: CGFloat = 14
    static let barNameShare: CGFloat = 0.46
    // The room kept at the end of a bar's track for its number.
    static let barValueRoom: CGFloat = 64
    static let statMinHeight: CGFloat = 104
    static let sparkHeight: CGFloat = 44
    static let meterHeight: CGFloat = 8
    static let cometHeight: CGFloat = 56

    // The strip of log volume above the lines.
    static let rhythmHeight: CGFloat = 50
    static let rhythmBars = 60
    static let rhythmGap: CGFloat = 2
}

// MARK: - Scroll cap

// How tall a block that scrolls inside a page may grow before it scrolls instead, such as
// tool output in a transcript. Set with `.scrollCap(_:)`, which scales it with the text.
enum ScrollCap {
    // A few readings or the tail of a command's output.
    static let short: CGFloat = 220
    // Log lines or a document to read before answering.
    static let medium: CGFloat = 320
    // A whole trace waterfall.
    static let tall: CGFloat = 460
}

// MARK: - Depth

// The app is flat. Surfaces part by colour and a hairline, and a shadow is kept for the
// two cases where something really is above the page.
struct Elevation {
    let opacity: Double
    let radius: CGFloat
    let y: CGFloat

    // Flat, for a part that only lifts in one of its states.
    static let none = Elevation(opacity: 0, radius: 0, y: 0)
    // A small part that slides over its own track: a switch thumb, a slider knob, the
    // chosen tab.
    static let raised = Elevation(opacity: 0.12, radius: 1.5, y: 1)
    // A surface over the window: a menu, a tooltip, a dialog.
    static let floating = Elevation(opacity: 0.16, radius: 18, y: 6)
}

extension View {
    func elevation(_ elevation: Elevation) -> some View {
        shadow(color: .black.opacity(elevation.opacity), radius: elevation.radius, y: elevation.y)
    }
}

// Shared dimensions for dialog and sheet forms.
enum FormMetrics {
    static let dialogWidth: CGFloat = 460
    static let sheetWidth: CGFloat = 680
    static let guidanceHeight: CGFloat = 96
    static let pairedFieldsWidth: CGFloat = 340
    static let rowLabelWidth: CGFloat = 68
    static let inlineRowWidth: CGFloat = 360
}

enum NumberFieldMetrics {
    static let compactWidth: CGFloat = 36
    // For a number that never passes two digits, in a row with no width to spare.
    static let twoDigitWidth: CGFloat = 24
    static let wideWidth: CGFloat = 60
}

// A settings rule row, read as one sentence, and the lifeline at the foot of its card.
enum SettingsRuleMetrics {
    static let stackedWidth: CGFloat = 680
    // The choice and its deadline share this width, so every row ends on the same edge
    // whether the deadline is shown or not.
    static let choiceWidth: CGFloat = 280
    static let lifelineHeight: CGFloat = ControlHeight.sm
}

// The sizes Dispatch's sheet holds to, so the request list, the address and the answer
// line up the same way whatever is in them.
enum DispatchMetrics {
    static let sheet = CGSize(width: 1020, height: 720)
    static let libraryWidth: CGFloat = 236
    static let titleRowHeight: CGFloat = 50
    static let addressLineHeight: CGFloat = 46
    static let goesToHeight: CGFloat = 30
    static let wireHeight: CGFloat = 2
    // A parameter or header row, and the columns its kind and name keep.
    static let rowHeight: CGFloat = 34
    static let kindWidth: CGFloat = 40
    static let nameWidth: CGFloat = 168
    static let responseHeaderHeight: CGFloat = 44
    // Room for the longest wait the counter shows, so its ticking moves nothing beside it.
    static let elapsedWidth: CGFloat = 56
    static let dot: CGFloat = 6
    static let spinner: CGFloat = 16
}

enum ReviewMetrics {
    static let askWidth: CGFloat = 640
    static let askHeight: CGFloat = 760
    static let columnsWidth: CGFloat = 680
    static let rangeHeight: CGFloat = 44
    static let rangeStripHeight: CGFloat = 30
    static let fileNameWidth: CGFloat = 260
    // The change receipt in the ask stops at nine and a half rows and scrolls inside, so
    // a big review keeps the card one size and the half row says there is more.
    static let receiptListHeight: CGFloat = ControlHeight.md * 9.5
    static let receiptBarWidth: CGFloat = 84
    // Room for a row's file count and its "+n −n", so the bars line up down the list.
    static let receiptCountWidth: CGFloat = 52
    static let receiptFiguresWidth: CGFloat = 88
    static let findingsWidth: CGFloat = 1000
    static let findingsListWidth: CGFloat = 280
}

// The Swarm pane beside a session's chat: wide enough for the team to stand in one row
// and a post's header to fit on one line, narrow enough that the chat keeps most of the
// window. In a small window it gives way down to its narrowest before the chat does.
enum SwarmMetrics {
    static let inspectorWidth: CGFloat = 310
    static let inspectorBreakpoint: CGFloat = 1000
    static let mapWideWidth: CGFloat = 680
    static let mapHeight: CGFloat = 440
    static let mapCardWidth: CGFloat = 212
    static let mapCardHeight: CGFloat = 124
    static let mapCore: CGFloat = 184
    static let mapCoreMark: CGFloat = 48
    static let mapRowGap: CGFloat = 48
    static let mapEdge: CGFloat = 24
    static let mapCompactCoreRoom: CGFloat = 260
    static let mapSpatialLimit = 8
    static let mapWire: CGFloat = 1
    static let mapPoint: CGFloat = 4
    static let mapLineOpacity: CGFloat = 0.28
    static let mapMutedOpacity: Double = 0.5
    static let mapTilt: Double = 2
    static let mapHighlightOpacity: Double = 0.06
    static let inspectionWidth: CGFloat = 800
    static let previewPosts = 3
    static let paneWidth: CGFloat = 436
    static let paneMinWidth: CGFloat = 240
    // The room the chat keeps beside the pane before the pane starts to give way.
    static let chatMinWidth: CGFloat = 460
    // A member's state, the size of a session's light.
    static let stateDot: CGFloat = 6
    // A member's tile, and the coordinator's, which leads the team.
    static let tile: CGFloat = ControlHeight.md
    static let leadTile: CGFloat = 34
    // The small tile of a member on its coordinator's card in the sidebar.
    static let postTile: CGFloat = ControlHeight.xs
    // The state dot on a tile's corner, and the larger one that carries a tick.
    static let tileDot: CGFloat = 10
    static let tileTick: CGFloat = 13
    // A bobblehead's head on its own: beside a member's name in a line of text, and in
    // the row of heads on the receipt.
    static let postHead: CGFloat = ControlHeight.sm
    static let receiptHead: CGFloat = ControlHeight.md
    // The row of heads the board hangs from: its height, a head in it, the most room one
    // seat takes, the ring that stands in for a member still to join, how high the
    // thread under a head starts, and how far a head hops and drops.
    static let headsRow: CGFloat = 132
    static let seatHead: CGFloat = ControlHeight.xl
    static let seatWidth: CGFloat = 84
    static let seatGhost: CGFloat = 30
    static let seatThread: CGFloat = 92
    static let headHop: CGFloat = 6
    static let headDrop: CGFloat = 26
    // The board as a branch graph. The trunk is the coordinator's lane, and each lane
    // after it stands a step further in. The step tightens for a team too large for the
    // usual one. The gutter keeps room past the last lane and is never narrower than the
    // lanes of a team of five.
    static let trunk: CGFloat = 24
    static let laneStep: CGFloat = 20
    static let laneStepTight: CGFloat = 14
    static let lanesBeforeTight = 5
    static let laneRoom: CGFloat = 20
    // How far above a row's mark a lane starts to bend into or out of the trunk.
    static let laneBend: CGFloat = 20
    static let laneLine: CGFloat = 2
    static let tailLine: CGFloat = 1.5
    static let threadLine: CGFloat = 1.5
    static let threadLit: CGFloat = 2.5
    // The gap a thread leaves where it passes under a lane: how wide and how tall.
    static let threadGap = CGSize(width: 6, height: 10)
    // A post's node, the larger mark that carries a glyph (a problem, a sign-off, a
    // merge), the ring where a post lands, the dot where a lane starts, the bar that
    // caps a lane, the cap of a working lane, and the bead that runs down one.
    static let node: CGFloat = 9
    static let mark: CGFloat = 13
    static let ring: CGFloat = 7
    static let joinDot: CGFloat = 6
    static let laneCap: CGFloat = 8
    static let workingCap: CGFloat = 7
    static let bead: CGFloat = 7
    // How far up a lane a bead starts its run, and how far the dashes of a working lane
    // reach above the present moment.
    static let beadRun: CGFloat = 190
    static let flowReach: CGFloat = 150
    // A post's card on the board: the gap between two cards, the room its heading takes
    // (a head tall), and the rail down its leading edge, at rest and under the pointer.
    static let postGap: CGFloat = Space.sm
    static let postHeading: CGFloat = ControlHeight.lg
    static let postRail: CGFloat = 3
    static let postRailLit: CGFloat = 4
    // How much of its author's colour the card takes, on paper and on charcoal: at rest,
    // under the pointer, and for its edge. Kept faint so the words on it stay readable.
    static let postWash: (light: CGFloat, dark: CGFloat) = (0.08, 0.13)
    static let postWashLit: (light: CGFloat, dark: CGFloat) = (0.13, 0.19)
    static let postEdge: (light: CGFloat, dark: CGFloat) = (0.15, 0.24)
    // The line that says what happened to a member, and the one that marks the present.
    static let eventRow: CGFloat = 26
    static let nowRow: CGFloat = 34
    // The card a member's head opens, the head on it, and its pointer.
    static let memberCard: CGFloat = 308
    static let cardHead: CGFloat = 40
    static let cardNotch = CGSize(width: 12, height: 6)
    // The crew strip in the foot of a coordinator's card in the sidebar: its height, the
    // swarm mark it starts with, and how far apart its tiles sit when there is room.
    static let crewStrip: CGFloat = ControlHeight.lg
    static let crewMark: CGFloat = 14
    static let crewStep: CGFloat = 26
    // The most places the strip has. A larger team ends in a tile that counts the others.
    static let crewPlaces = 9
    // The room the strip's count needs before it is shown.
    static let crewCountRoom: CGFloat = 78
    // The panel a swarm is started from, and its task field.
    static let launchWidth: CGFloat = 552
    static let launchTaskHeight: CGFloat = 96
    // The team card in that panel. Each role is one row: its name in the first lane, its
    // tiles in the diagram, and its agent in the room that is left.
    static let launchNameLane: CGFloat = 112
    static let launchDiagram: CGFloat = 216
    static let launchRow: CGFloat = 40
    static let launchRowStep: CGFloat = 68
    // From one worker slot to the next, and the most slots the card offers.
    static let launchSlotStep: CGFloat = 37
    static let launchSlots = 6
    // How far a worker's tile jumps when its brief lands.
    static let launchHop: CGFloat = 5
}

// The stage Hype mode draws a turn on. The map is laid out on a disc of `discRadius`
// seen at a slant, and everything on it is placed in the disc's own points, so the whole
// map scales as one when the pane is small.
enum StageMetrics {
    static let sideColumn: CGFloat = 172
    static let readingsWidth: CGFloat = 232
    static let planMinWidth: CGFloat = 720
    static let requestWidth: CGFloat = 760
    static let captionWidth: CGFloat = 720
    static let captionText: CGFloat = Typography.Size.title
    static let captionReserve: CGFloat = 380
    static let mapMinHeight: CGFloat = 220
    static let mapMaxHeight: CGFloat = 420
    static let focusedMapHeight: CGFloat = 180
    static let answerReadingHeight: CGFloat = 160
    static let cardWidth: CGFloat = 540
    static let historyWidth: CGFloat = 430
    static let callRow: CGFloat = 30
    static let callVerb: CGFloat = 38
    // The plan's marks and the line that ties them.
    static let planMark: CGFloat = 14
    static let planGutter: CGFloat = 26
    // How far the rings spread from the plate when the prompt lands on it. The plate is
    // wide, so they go a short way.
    static let plateReach: CGFloat = 1.2

    // The disc and what stands on it.
    static let discRadius: CGFloat = 262
    static let rings: [CGFloat] = [105, 160, 215]
    static let sectorRadius: CGFloat = 270
    static let labelRadius: CGFloat = 284
    static let dialInner: CGFloat = 253
    static let dialLong: CGFloat = 246
    static let dialOuter: CGFloat = 260
    // How much of its height the disc keeps when seen at the map's slant.
    static let tilt: CGFloat = 0.42
    static let coreRadius: CGFloat = 54
    // How far above the disc's centre the core hangs.
    static let coreLift: CGFloat = 150
    static let node: CGFloat = 3.2
    static let foundNode: CGFloat = 2.2
    static let readRing: CGFloat = 6.5
    static let nodeReach: CGFloat = 18
    static let bar: CGFloat = 4
    // The room the map needs at full size, and how small it may be drawn.
    static let mapWidth: CGFloat = 640
    static let mapHeight: CGFloat = 470
    static let maxScale: CGFloat = 1.15
    // How far above the disc's centre the core and its light reach.
    static let mapRise: CGFloat = 247
    // A line that runs under a row while its call is at work.
    static let line: CGFloat = 2

    // The tape: every call of the turn on one line of time, in three rows. Chapters name
    // the steps of the plan, blocks are the calls, and the ruler counts the time.
    static let tapeHeight: CGFloat = 108
    static let tapeChapterRow: CGFloat = 36
    static let tapeRulerRow: CGFloat = 24
    static let tapeInfo: CGFloat = 96
    static let tapeState: CGFloat = 152
    static let tapeBlock: CGFloat = 24
    static let tapePicked: CGFloat = 32
    static let tapeMinBlock: CGFloat = 3
    // A thought is a thread of dots, so a long one does not outweigh the calls.
    static let tapeDot: CGFloat = 2.4
    static let tapeDotGap: CGFloat = 5
    // How far a thread's dots swing while the thought runs.
    static let tapeRipple: CGFloat = 2.4
    // A step's numbered mark, and the narrowest stretch its title is written in.
    static let tapeMark: CGFloat = 16
    static let tapeTitleRoom: CGFloat = 26
    // The ruler's marks, and the least room between two that carry a time.
    static let tapeTick: CGFloat = 5
    static let tapeMinorTick: CGFloat = 3
    static let tapeTickGap: CGFloat = 74
    // The lens under the pointer: how far it reaches each way, how hard it pulls the
    // tape apart at its centre, and how much taller a block at its centre stands.
    static let tapeLensReach: CGFloat = 170
    static let tapeLensStrength: CGFloat = 2.6
    static let tapeLensLift: CGFloat = 10
    // The flag that rides the head above the tape, and the room it is drawn in.
    static let tapeFlagHeight: CGFloat = 26
    static let tapeFlagRoom: CGFloat = 28
    static let tapeFlagSubject: CGFloat = 250
    // The card for the call under the pointer.
    static let tapeCard: CGFloat = 300
    // The light round the head, and the room kept beside the track so it is not cut.
    static let tapeGlow: CGFloat = 46
    static let tapeBleed: CGFloat = 16
    // The band of light that crosses a finished tape, and how high a block hops under it.
    static let tapeSweep: CGFloat = 140
    static let tapeHop: CGFloat = 8
    // The shortest stretch of time the tape shows, so a turn's first calls do not each
    // fill the line.
    static let tapeMinSpan: TimeInterval = 46
    // The room kept free past the newest call, as a share of the turn so far.
    static let tapeLead: Double = 1.12
}

// The bars that stand in for content still being read, and the rule that runs while it is.
enum LoadingMetrics {
    // A line of words, and the quieter line under it.
    static let line: CGFloat = 10
    static let softLine: CGFloat = 8
    // How long the words stood in for are: a figure, a word, a label, a name, a sentence.
    static let figure: CGFloat = 44
    static let word: CGFloat = 64
    static let label: CGFloat = 96
    static let name: CGFloat = 150
    static let sentence: CGFloat = 240
    // A line number in a diff's gutter.
    static let gutter: CGFloat = 22
    static let rule: CGFloat = 2
}

// A workspace with no project: the frame that holds the person and the agent, the two
// seats and the wire between them, and how wide the empty session's greeting reads.
enum ScratchMetrics {
    static let pairWidth: CGFloat = 236
    static let seat: CGFloat = 76
    static let wire: CGFloat = 72
    static let greetingWidth: CGFloat = 560
    // The name row of the New workspace sheet and a row of its project list.
    static let nameRow: CGFloat = 44
    static let memberRow: CGFloat = 62
}

// A menu of two choices made as a pair: its width, the gap the wire crosses between the
// two columns, a column's heading, the marks at the wire's ends, and the room kept for
// the foot under a list long enough to scroll.
enum PairedMenuMetrics {
    static let width: CGFloat = 456
    static let wireGap: CGFloat = 40
    static let heading: CGFloat = 26
    static let tick: CGFloat = 14
    static let tickLine: CGFloat = 2
    static let edge: CGFloat = 1.5
    static let nub: CGFloat = 5
    static let port: CGFloat = 7
    static let comet: CGFloat = 6
    static let dot: CGFloat = 6
    static let footRoom: CGFloat = 96
    static let dimmed: Double = 0.4
}

// The chevron that opens and closes a row, and what it shows while it is pointed at: the
// round seat behind it, how far it leans toward the state a click would give, the lift
// of the tile beside it, the slips that slide out under that tile, and how far the open
// cards gather up toward the row.
enum DisclosureMetrics {
    static let slotWidth: CGFloat = 14
    static let slotHeight = ControlHeight.md
    static let seat = ControlHeight.xs
    static let glyph: CGFloat = 9
    static let headingGlyph: CGFloat = 8
    static let lean: Double = 24
    static let pressScale: CGFloat = 0.8
    static let tileLift: CGFloat = 1.5

    // One slip per session, up to three. Each is narrower and taller than the one
    // above it, so they read as a pile seen from its edge.
    static let slipWidths: [CGFloat] = [20, 15, 10]
    static let slipHeights: [CGFloat] = [2.5, 4.5, 6.5]
    static let slipStrengths: [Double] = [0.55, 0.42, 0.3]
    static let slipCorner: CGFloat = 3
    static let slipStrip: CGFloat = 8
    static var slipLimit: Int { slipWidths.count }

    // A card further down the rail has further to come, up to a few rows down.
    static let gatherNearest: CGFloat = 2
    static let gatherStep: CGFloat = 1
    static let gatherRows = 3
    // The cards take turns, and stop counting after this many.
    static let turnLimit = 5

    static func gather(row: Int) -> CGFloat {
        gatherNearest + gatherStep * CGFloat(min(max(row, 0), gatherRows))
    }
}

enum SkillsMetrics {
    // One column per agent, narrow enough that four leave the package names room.
    static let hostColumnWidth: CGFloat = 160
}
