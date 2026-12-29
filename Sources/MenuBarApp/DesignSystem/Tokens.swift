import SwiftUI
import StationCore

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
        static let heading: CGFloat = 28
        static let figure: CGFloat = 34
    }

    // The name of a whole screen.
    static let display = Font.serif(Size.display)
    static let heading = Font.serif(Size.heading)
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
    // Something held up off a painting, such as the code on the pairing stage, which has
    // to part from a busy picture rather than from a plain page.
    static let lifted = Elevation(opacity: 0.34, radius: 13, y: 10)
    // A chip or a badge laid on a painting.
    static let onPicture = Elevation(opacity: 0.3, radius: 4, y: 2)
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
    static let wideRowLabelWidth: CGFloat = 96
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
    // Below this width the page folds the request list behind a button, the way the
    // narrow sheet does.
    static let compactPageWidth: CGFloat = 760
    static let sheet = CGSize(width: 1020, height: 720)
    static let libraryWidth: CGFloat = 236
    // Tall enough for the request's name in the heading serif.
    static let titleRowHeight: CGFloat = 60
    // The bar under the response header that says how long the answer took.
    static let timingBarHeight: CGFloat = 6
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

// The dialog that pairs a phone: a stage on the left that holds the app mark or the code,
// and the words on the right. The stage is drawn as a picture, so its parts are placed by
// these points rather than by layout.
enum PairingMetrics {
    static let dialogWidth: CGFloat = 660
    static let stage = CGSize(width: 288, height: 320)
    // The code is the only thing on the stage a phone reads, so it gets most of it.
    static let mark: CGFloat = 112
    static let markCorner: CGFloat = 22
    static let markCentre = CGPoint(x: 144, y: 160)
    static let code: CGFloat = 248
    static let codeCorner: CGFloat = 16
    static let codePadding: CGFloat = 14
    static let codeCentre = CGPoint(x: 144, y: 140)
    // Where the painting is pinned, so the train and the station house stay in view.
    static let sceneFocus: CGFloat = 0.84
    static let sceneZoom: CGFloat = 1.06
    // The ring of time left, measured from the edge of the code to the middle of its line.
    static let timeRingGap: CGFloat = 5.5
    static let timeRingCorner: CGFloat = 21
    // The ring round the mark while a phone is on it, over a wider pale line.
    static let haloGap: CGFloat = 9
    static let haloCorner: CGFloat = 30
    static let ringLine: CGFloat = 3
    static let haloUnderLine: CGFloat = 8
    static let echoLine: CGFloat = 2
    static let echoReach: CGFloat = 1.45
    static let badge: CGFloat = 34
    static let badgeEdge: CGFloat = 3
    static let badgeGlyph: CGFloat = 17
    // The chips that sit at the foot of the stage.
    static let chipHeight: CGFloat = 26
    static let chipInset: CGFloat = 12
    static let chipRise: CGFloat = 8
    static let copyButton = CGSize(width: 22, height: 20)
    // The right column.
    static let columnHeight: CGFloat = 320
    static let headingLine: CGFloat = 27
    static let readingLine: CGFloat = 19
    static let detailLine: CGFloat = 17
    static let rowTile: CGFloat = 28
    static let stepMark: CGFloat = 22
    static let statusHeight: CGFloat = 40
    static let statusDot: CGFloat = 7
    static let readingTile: CGFloat = 30
    static let readingHeight: CGFloat = 58
    static let paneRise: CGFloat = 6
    static let closeButton: CGFloat = 26
    static let closeInset: CGFloat = 14
    // Room kept beside the heading for the close button.
    static let headingTrailing: CGFloat = 28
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

// A case board: the brief's two columns, the board's leads beside their evidence, the
// diagnosis report and its side column, and the parts each is built from.
enum CaseMetrics {
    // The widest a page of the case runs, and the width under which its side column
    // drops below the main one.
    static let briefWidth: CGFloat = 1040
    static let reportWidth: CGFloat = 1080
    static let columns: CGFloat = 860
    static let kitWidth: CGFloat = 384
    static let leadsWidth: CGFloat = 332
    static let reportSide: CGFloat = 360
    static let problemHeight: CGFloat = 174
    // The status mark a kit row, a lead and a ruled-out row share.
    static let mark: CGFloat = 14
    static let markLine: CGFloat = 1.5
    static let markDot: CGFloat = 6
    static let kitLabel: CGFloat = 76
    static let rail: CGFloat = 3
    // An evidence stub: its number, its kind tile, its thumbnail and its row.
    static let stubHeight: CGFloat = 48
    static let stubNumber: CGFloat = 18
    static let stubThumb = CGSize(width: 64, height: 26)
    static let stubColumn: CGFloat = 280
    // The timeline: the column of lane names, the rail of flags, a lane, the row of
    // evidence marks and a mark on it.
    static let timelineLabel: CGFloat = 132
    static let timelineFlag: CGFloat = 18
    static let timelineFlagRows = 2
    static let timelineLane: CGFloat = 34
    static let timelineMarks: CGFloat = 26
    static let timelineMark: CGFloat = 18
    static let timelineAxis: CGFloat = 16
    static let timelineLine: CGFloat = 1.5
    // A drag shorter than this is a click that missed, not a stretch to ask about.
    static let timelineDrag: CGFloat = 6
    // The diagnosis: a figure of the chain, a step's number and the bars of the meter
    // that says how sure the agent is.
    static let figureWidth: CGFloat = 150
    static let stepNumber: CGFloat = 22
    static let sureBar = CGSize(width: 22, height: 6)
    static let popover: CGFloat = 320
    // The card that says how a run ended: its mark, the ring round a mark that is not a
    // seal, the mark on the one row the card folds to, that row, the column its actions
    // keep, how wide its words run and the bars of its small meter.
    static let endingMark: CGFloat = 44
    static let endingMarkLine: CGFloat = 1.5
    static let endingMarkSmall: CGFloat = 20
    static let endingRow: CGFloat = 44
    static let endingActions: CGFloat = 172
    static let endingProse: CGFloat = 760
    static let endingSureBar = CGSize(width: 13, height: 5)
    // How much of the card may still show at the top of the board once it counts as
    // scrolled away.
    static let endingPeek: CGFloat = 30
    // The seal: how many scallops run round its edge, how far each one's centre stands
    // from the middle and how big it is, as shares of the seal's size, the weight of its
    // edge and of its tick, how small it starts when it lands and how far the ring it
    // sends out spreads.
    static let sealScallops = 12
    static let sealReach: CGFloat = 0.414
    static let sealScallop: CGFloat = 0.127
    static let sealEdge: CGFloat = 1.6
    static let sealTick: CGFloat = 0.068
    static let sealLanding: CGFloat = 0.78
    static let sealRing: CGFloat = 1.7
}

// A page of a swarm's room, such as its brief or its handover: the widest it runs and its
// gutters, the width under which its side column drops below the main one, the side
// column, the widths and height under which it tightens, and the readers it opens.
enum HandoverMetrics {
    static let width: CGFloat = 1180
    static let gutter: CGFloat = 32
    static let columns: CGFloat = 810
    static let details: CGFloat = 356
    static let detailsShare: CGFloat = 0.4
    static let compact: CGFloat = 580
    static let shortPane: CGFloat = 420
    static let reader: CGFloat = 728
    static let diff: CGFloat = 950
}

// A swarm as a session shows it: the band under the tab deck, the board that hangs from
// it, the crew strip in the sidebar and the panel one is started from.
enum SwarmCanvasMetrics {
    // The width under which the header and the rows of Activity fold onto two lines.
    static let compact: CGFloat = 600
    static let column: CGFloat = 192
    // The widest a line of the thread with the coordinator runs, when its panel takes
    // the whole room.
    static let thread: CGFloat = 760
    // The columns of a row in Activity: its run time, and who it is from.
    static let author: CGFloat = 168
    static let stamp: CGFloat = 40
    static let ruler: CGFloat = 64
    static let lane: CGFloat = 44
    // How many lanes the weave shows before it scrolls, and the most of a short pane
    // it takes.
    static let lanesShown = 5
    static let weaveShare: CGFloat = 0.45
    static let trackMin: CGFloat = 440
    static let ribbonShare: CGFloat = 0.57
    static let marker: CGFloat = 22
    // The New swarm dialog card at its largest.
    static let wizardWidth: CGFloat = 960
    static let wizardHeight: CGFloat = 704
    // The plan on the dialog's Team step: a lane, and where along the trunk its parts
    // stand. Workers fork one after another from `planFork`, a `planForkStep` apart, and
    // merge back a `planMergeStep` apart, the last one `planMergeLead` short of the merge
    // node. A worker's check leaves its lane `planCheckLead` before its merge, and the
    // verifier's lane stops `planCheckEnd` short of the merge node. The lines of a team
    // whose size is still open lie `planBundle` apart.
    static let planLane: CGFloat = 40
    static let planHub: CGFloat = 26
    static let planFork: CGFloat = 92
    static let planForkStep: CGFloat = 16
    static let planMergeStep: CGFloat = 54
    static let planMergeLead: CGFloat = 40
    static let planCheckLead: CGFloat = 40
    static let planCheckEnd: CGFloat = 62
    static let planBundle: CGFloat = 8
    // Where a swarm's weave ends: the room past the last moment for the merge node, the
    // stub and the chat hub, how far in from that room's edges the two marks stand, and
    // the size of each.
    static let ending: CGFloat = 150
    static let endingHub: CGFloat = 42
    static let mergeNode: CGFloat = 24
    static let chatHub: CGFloat = 28
    // The team roster in that dialog: a row, and the columns that hold how many of a
    // role there are and which agent it runs on.
    static let rosterRow: CGFloat = 60
    static let rosterCount: CGFloat = 172
    static let rosterAgent: CGFloat = 156
    static let muted: Double = 0.42
    // A row in the activity list, and how far its opened part stands in: under the text
    // column in a wide pane, under the head in a narrow one.
    static let row: CGFloat = 32
    static let rowInset = Space.lg + stamp + Space.md + ControlHeight.xs + Space.md
}

enum SwarmMetrics {
    // A row of names only earns its space when each member can keep a readable label.
    static let bandCompactWidth: CGFloat = 560
    static let bandSummary: CGFloat = 60
    static let bandTeam: CGFloat = 56
    static let band = bandSummary + bandTeam
    static let bandFinished: CGFloat = 52
    static let bandTucked: CGFloat = 40
    static let seatMin: CGFloat = 144
    static let seatMax: CGFloat = 224
    static let seatLimit = 6
    static let teamWidth: CGFloat = 336
    static let record: CGFloat = 16
    // How much of the swarm's colour each of the band's surfaces takes over the card, on
    // paper and on charcoal: the floor from edge to edge, the record strip a step deeper,
    // and the selected member deepest. The plate is as deep as it can go on
    // paper before the amber of a waiting member stops reading on it.
    static let bandFloor: (light: CGFloat, dark: CGFloat) = (0.14, 0.10)
    static let bandStrip: (light: CGFloat, dark: CGFloat) = (0.19, 0.15)
    static let bandPlate: (light: CGFloat, dark: CGFloat) = (0.24, 0.21)
    // The rail of the swarm's full colour down the band's leading edge.
    static let bandRail: CGFloat = 3
    static let stageHead: CGFloat = 40
    static let seatHead = ControlHeight.lg
    static let tuckedHead: CGFloat = 22
    // The arcs from a picked head to the members it traded posts with: the thinnest, how
    // much each post adds, and the most posts that count.
    static let tieLine: CGFloat = 1
    static let tieStep: CGFloat = 0.5
    static let tieLimit = 4
    // A tick on the record: the room it takes clicks in, a post's mark, the taller one of
    // a problem or a sign-off, and a merge's diamond.
    static let tickHit = CGSize(width: 11, height: 15)
    static let tick = CGSize(width: 2, height: 7)
    static let tickTall = CGSize(width: 3, height: 11)
    static let tickMerge: CGFloat = 7
    // Where the record's ticks start and stop, clear of the time it began and of "now".
    static let recordLeading: CGFloat = 64
    static let recordTrailing: CGFloat = 48
    // The shortest stretch of time the record is drawn over, so the first posts of a
    // swarm do not start spread across the whole strip.
    static let recordMinSpan: TimeInterval = 48
    static let recordPeek: CGFloat = 268
    // The board that hangs from the band, and the card that takes a waiting member's
    // answer.
    static let boardWidth: CGFloat = 436
    static let askCard: CGFloat = 408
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
    // Heads beside a member's name in a line of text or on the board.
    static let postHead: CGFloat = ControlHeight.sm
    static let receiptHead: CGFloat = ControlHeight.md
    // How far a head hops and drops.
    static let headHop: CGFloat = 6
    static let headDrop: CGFloat = 26
    // A head carried from setup to its seat: how far it leans into the move, how far
    // it rocks each way as it settles where it lands, how high it rises off its line on the
    // way out and on the way back, and how far its one ring spreads.
    static let headLean: Double = 10
    static let headBobble: [Double] = [-11, 7, -4, 2]
    static let headRise: (out: CGFloat, back: CGFloat) = (6, 9)
    static let headRingReach: CGFloat = 1.75
    // The board as a branch graph. The trunk is the coordinator's lane, and each lane
    // after it stands a step further in. The step tightens for a team too large for the
    // usual one. The gutter keeps room past the last lane and is never narrower than the
    // lanes of a team of five.
    static let trunk: CGFloat = 24
    static let laneStep: CGFloat = 20
    static let laneStepTight: CGFloat = 14
    static let laneSpanMax: CGFloat = 112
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
    static let memberCard = teamWidth
    static let cardHead: CGFloat = 40
    static let cardNotch = CGSize(width: 12, height: 6)
    // The crew strip in the foot of a coordinator's card in the sidebar: its height, the
    // swarm mark it starts with, and how far apart its tiles sit when there is room.
    static let crewStrip: CGFloat = ControlHeight.lg
    static let crewMark: CGFloat = 14
    static let crewStep: CGFloat = 26
    // The most places the strip has. A larger team ends in a tile that counts the others.
    static let crewPlaces = 9
    // The room the strip always keeps at its end for the run's state.
    static let crewCountRoom: CGFloat = 78
    // A line of a session that owns several swarms carries the swarm's name, so its
    // tiles are a step smaller and the name always keeps some room.
    static let lineTile: CGFloat = 16
    static let lineStep: CGFloat = 19
    static let lineName: CGFloat = 56
    // How many swarms a card gives a line each. The rest wait behind one row.
    static let cardLines = 3
    // The rail of stops under a session's tabs, and the most room a stop gives its name
    // before and after the rail runs short.
    static let rail: CGFloat = 46
    static let stopName: CGFloat = 192
    static let stopNameTight: CGFloat = 96
    // The tallest the queue stands over a room's composer, so the thread with the
    // coordinator keeps some of the panel.
    static let roomQueue: CGFloat = 162
}

// A post thrown from one head to another: how high its arc rises over the heads (a share
// of the distance, within limits, and never out of the room above them), the bead, its
// comet tail, and the thread it leaves behind for a moment.
enum PostFlightMetrics {
    static let riseShare: CGFloat = 0.09
    static let rise: ClosedRange<CGFloat> = 7...22
    static let headroom: CGFloat = 7
    static let bead: CGFloat = 7
    static let diamond: CGFloat = 8
    static let comet: CGFloat = 3
    static let tail: CGFloat = 46
    static let tailShare: CGFloat = 0.4
    static let thread: CGFloat = 1.5
    static let threadOpacity: Double = 0.45
    static let ring: CGFloat = 8
    static let ringReach: CGFloat = 3.4
}

// A track of stops: how faint a stop is while it cannot be opened, and how far the ring
// of a stop that has just been completed spreads.
enum StepTrackMetrics {
    static let blocked: Double = 0.6
    static let ring: CGFloat = 2.2
}

// A branch graph on a time axis: how far from a lane a fork or a merge starts to bend, the
// trunk, a lane and a route, a connector that is lit, how far a route bulges and how much
// further for each lane it crosses, the bead of a commit and its rim, and how faint a
// part is drawn while it is not the one being read.
enum WeaveMetrics {
    static let grid: CGFloat = 14
    static let dot: CGFloat = 1.5
    static let curve: CGFloat = 0.74
    static let dash: [CGFloat] = [5, 6]
    static let bend: CGFloat = 14
    static let trunk: CGFloat = 3
    static let lane: CGFloat = 2
    static let route: CGFloat = 1.5
    static let lit: CGFloat = 2.5
    static let bulge: CGFloat = 16
    static let bulgeStep: CGFloat = 3
    static let bead: CGFloat = 14
    static let beadRim: CGFloat = 3
    static let trunkOpacity: Double = 0.62
    static let laneOpacity: Double = 0.5
    static let ghost: Double = 0.24
    static let ghostSaturation: Double = 0.3
}

// An `OpeningRow`: the rail down the leading edge of a row that carries weight, and how
// far a row fades while something else is picked.
enum OpeningRowMetrics {
    static let rail: CGFloat = 3
    static let dimmed: Double = 0.3
}

// A `BranchTracker`: the bar that stands for one step.
enum BranchTrackerMetrics {
    static let segment = CGSize(width: 11, height: 3)
}

// A `DecisionStrip`: its height, the rail down its leading edge, the round behind its
// mark, and the widest a command may run before it loses its middle.
enum DecisionStripMetrics {
    static let height: CGFloat = 52
    static let rail: CGFloat = 3
    static let mark = ControlHeight.lg
    static let code: CGFloat = 280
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
    static let width: CGFloat = 560
    static let row: CGFloat = 48
    static let tile = ControlHeight.md
    // How much white the tile of the solid pick takes, and how strong the quieter
    // words on that fill are.
    static let tileOnFill: Double = 0.15
    static let quietOnFill: Double = 0.76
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

// A menu whose rows unfold into tiles: its width when it does not take its control's,
// a row at rest and open, the heading an open row keeps, the mark on a row and the chip
// on a tile, the two boxes that say a row splits, how far words travel as a row opens,
// how much accent a tile under the pointer takes, and what a press adds.
enum UnfoldingMenuMetrics {
    static let width: CGFloat = 248
    static let row: CGFloat = 48
    static let openRow: CGFloat = 126
    static let heading = ControlHeight.md
    static let mark: CGFloat = 22
    static let chip: CGFloat = 26
    static let chipWash: Double = 0.10
    static let box = CGSize(width: 6, height: 9)
    static let boxCorner: CGFloat = 1.5
    static let boxLine: CGFloat = 1.5
    static let travel = Space.md
    static let hotWash = Theme.wash(Theme.accentNSColor, light: 0.10, dark: 0.16)
    static let hotEdge: Double = 0.24
    static let pressed: Double = 0.04
    static let dip: CGFloat = 1
}

// The Find dialog: its width, the room its results take, a file's row and a line's row in
// them, the column a line's number sits in, the line that runs across the top of the
// results when a filter changes, and the panel that lists every file type.
enum FindMetrics {
    static let dialogWidth: CGFloat = 500
    static let results: CGFloat = 320
    static let fileRow: CGFloat = 30
    static let lineRow: CGFloat = 26
    static let lineNumber: CGFloat = 36
    static let sweep: CGFloat = 2
    static let typePanelWidth: CGFloat = 272
    static let typeList: CGFloat = 224
    static let typeName: CGFloat = 78
    static let typeCount: CGFloat = 58
    static let typeBar: CGFloat = 3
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

// The Repertoire sheet: its size, the list of packages and a marketplace's card.
enum SkillsMetrics {
    static let sheetWidth: CGFloat = 1080
    static let sheetHeight: CGFloat = 720
    // The room kept between the sheet and the edge of a small screen.
    static let screenMargin: CGFloat = 80
    // One column per agent. It holds a single control, so the package column keeps
    // most of the sheet.
    static let hostColumnWidth: CGFloat = 104
    // A package row: its name over one line of description.
    static let rowHeight: CGFloat = 50
    static let searchWidth: CGFloat = 232
    static let sourceMenuWidth: CGFloat = 220
    // The package counts on a marketplace's card, so the buttons after them line up.
    static let sourceCountsWidth: CGFloat = 96
}

// The Other Machine page: its list of sessions beside the open one, and how wide the open
// conversation reads.
enum RemoteMetrics {
    static let listWidth: CGFloat = 280
    static let readingWidth: CGFloat = 760
    static let composerHeight: CGFloat = 64
}

// Blame in the Explorer: the column beside the line numbers, the rail that says how old
// a commit is, the commit card, and the mark a tree row wears for its last change.
enum BlameMetrics {
    static let column: CGFloat = 196
    static let rail: CGFloat = 3
    // The rail of the commit under the pointer.
    static let railLit: CGFloat = 4
    static let railInset: CGFloat = 1
    static let date: CGFloat = 74
    static let labelLeading: CGFloat = 13
    static let labelTrailing: CGFloat = 10
    static let labelGap: CGFloat = 10
    static let card: CGFloat = 344
    // How strong a rail is for each step of its commit's age, newest first.
    static let heat: [Double] = [1, 0.66, 0.42, 0.27, 0.16]
    // The washes laid across the lines of the commit under the pointer.
    static let wash: Double = 0.07
    static let uncommittedWash: Double = 0.09
    // The line under the pointer: the same fill a row takes there.
    static let lineFill: Double = 0.05
    static let flash: Double = 0.22
    // Labels and rails take turns to land, and stop counting after this many.
    static let turnLimit = 16
    static let labelTravel: CGFloat = 10
    // How long the pointer rests on a line before its card opens.
    static let rest: TimeInterval = 0.32
    // The author's tile on the card and on a tree row, and the card's file strip.
    static let tile: CGFloat = 30
    static let rowTile: CGFloat = 16
    static let strip: CGFloat = 8
    static let stripMark: CGFloat = 2
    static let stripSegment: CGFloat = 4
    static let age: CGFloat = 22
    // The room kept above a line that is jumped to.
    static let jumpRoom: CGFloat = 80

    static func heat(step: Int) -> Double { heat[min(max(step, 0), heat.count - 1)] }
}
