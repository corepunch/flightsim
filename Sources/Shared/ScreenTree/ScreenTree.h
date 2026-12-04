#ifndef SCREEN_TREE_H
#define SCREEN_TREE_H

#include <stdbool.h>
#include <string.h>

// The screen layout language of every game, flight and Arcline alike.
//
// A screen is a tree in UI/screens/<name>.json:
//
//   { "type": "Screen", "children": [
//       { "type": "Toolbar", "title": "browser.title", "kicker": "browser.kicker", "children": [
//           { "type": "Button", "action": "back", "title": "browser.back", "icon": "back", "role": "back" },
//           { "type": "Button", "action": "create", "title": "browser.create", "icon": "create", "selected": "$creating" },
//           { "type": "Button", "action": "join", "title": "browser.join", "icon": "join", "role": "primary",
//             "visible": "$canJoin" } ] },
//       { "type": "UniformGrid", "columns": 2, "children": [
//           { "type": "List", "id": "games", "dataSource": "games" },
//           { "type": "View", "id": "details" } ] } ] }
//
// The tree says what a screen holds and how it is arranged. The screen's code
// only binds it: values for "$name" and for data sources, a delegate that
// receives actions, and content for View nodes. Every size and position comes
// from the solver below and every colour, font and icon from the game's skin,
// so no screen can place or restyle a control.
//
// This header is the whole contract: the vocabulary both loaders check files
// against, the measurements both renderers draw with, and the solver both use
// for frames. SpriteKit (Sources/UI) and UIKit (Arcline) only draw the result.

// MARK: - Vocabulary

typedef enum {
    ScreenNodeScreen,        // the root: a Toolbar, then one body node
    ScreenNodeToolbar,       // "title", "kicker", "style"; its children run left to right
    ScreenNodeButton,        // "action", "title", "icon", "role", "visible", "enabled", "selected"
    ScreenNodeReadout,       // a value in the toolbar, such as credits: "dataSource"
    ScreenNodeGrid,          // one row of columns; "columns" lists their relative widths
    ScreenNodeUniformGrid,   // equal cells, "columns" across
    ScreenNodeList,          // framed rows from "dataSource"; "style": "fitted" shows every row
    ScreenNodeMenu,          // a column of buttons from "dataSource"; "selected" is the highlighted one's index
    ScreenNodeReport,        // a results page from "dataSource", centred, scrolling when taller
    ScreenNodeView,          // content the delegate supplies for "id"
    ScreenNodeKindCount
} ScreenNodeKind;

static const char *const ScreenNodeKindNames[ScreenNodeKindCount] = {
    "Screen", "Toolbar", "Button", "Readout", "Grid", "UniformGrid", "List", "Menu", "Report", "View",
};

// A back button leads the bar; the others sit at its trailing end in the
// order they are written, so the last one has the corner. The primary action
// keeps its label longest when the bar runs out of room.
typedef enum { ScreenRoleAction, ScreenRoleBack, ScreenRolePrimary, ScreenRoleCount } ScreenButtonRole;
static const char *const ScreenRoleNames[ScreenRoleCount] = { "action", "back", "primary" };

// What a button means. A skin draws each one its own way: the flight games
// from an authored atlas whose columns follow this order, Arcline from system symbols.
typedef enum {
    ScreenIconBack, ScreenIconHome, ScreenIconMissions, ScreenIconPrevious, ScreenIconNext, ScreenIconSkip,
    ScreenIconLaunch, ScreenIconReplay, ScreenIconCreate, ScreenIconJoin, ScreenIconStart, ScreenIconSettings,
    ScreenIconSave, ScreenIconBindings, ScreenIconConfirm, ScreenIconPrivacy, ScreenIconCount
} ScreenIcon;
static const char *const ScreenIconNames[ScreenIconCount] = {
    "back", "home", "missions", "previous", "next", "skip", "launch", "replay",
    "create", "join", "start", "settings", "save", "bindings", "confirm", "privacy",
};

// A toolbar over a screen's own art drops its plate and rule.
typedef enum { ScreenToolbarPlain, ScreenToolbarClear, ScreenToolbarStyleCount } ScreenToolbarStyle;
static const char *const ScreenToolbarStyleNames[ScreenToolbarStyleCount] = { "plain", "clear" };

// How a skin draws the controls. A game names one in its skin with an accent
// colour; the tree, the measurements and the solver are the same for both.
typedef enum {
    ScreenSkinNeon,          // lit: the primary button is filled with the accent and glows, the others are tinted outlines
    ScreenSkinHeritage,      // painted: the same shapes flat, squarer, with a keyline inside the filled button
    ScreenSkinStyleCount
} ScreenSkinStyle;
static const char *const ScreenSkinStyleNames[ScreenSkinStyleCount] = { "neon", "heritage" };

static inline int ScreenNameIndex(const char *const *names, int count, const char *name) {
    for (int i = 0; name && i < count; i++) if (!strcmp(names[i], name)) return i;
    return -1;
}
static inline int ScreenNodeKindNamed(const char *name) { return ScreenNameIndex(ScreenNodeKindNames, ScreenNodeKindCount, name); }
static inline int ScreenRoleNamed(const char *name) { return ScreenNameIndex(ScreenRoleNames, ScreenRoleCount, name); }
static inline int ScreenIconNamed(const char *name) { return ScreenNameIndex(ScreenIconNames, ScreenIconCount, name); }
static inline int ScreenSkinStyleNamed(const char *name) {
    return ScreenNameIndex(ScreenSkinStyleNames, ScreenSkinStyleCount, name);
}
static inline int ScreenToolbarStyleNamed(const char *name) {
    return ScreenNameIndex(ScreenToolbarStyleNames, ScreenToolbarStyleCount, name);
}

static inline bool ScreenWordListHas(const char *list, const char *word) {
    size_t length = word ? strlen(word) : 0;
    if (!length) return false;
    for (const char *at = list; (at = strstr(at, word)); at += length)
        if ((at == list || at[-1] == ' ') && (at[length] == ' ' || !at[length])) return true;
    return false;
}

// The attributes a node may carry besides "type" and "children". A file that
// names anything else is rejected, which is what keeps screens from growing
// private options.
static inline const char *ScreenNodeAttributes(ScreenNodeKind kind) {
    switch (kind) {
        case ScreenNodeScreen: return "fullWidth";
        case ScreenNodeToolbar: return "title kicker style";
        case ScreenNodeButton: return "action title icon role visible enabled selected";
        case ScreenNodeReadout: return "dataSource visible";
        case ScreenNodeGrid: case ScreenNodeUniformGrid: return "id columns width visible";
        case ScreenNodeList: return "id dataSource style width visible";
        case ScreenNodeMenu: return "id dataSource selected visible";
        case ScreenNodeReport: return "id dataSource visible";
        case ScreenNodeView: return "id width scrolls visible";
        default: return "";
    }
}
static inline bool ScreenNodeAccepts(ScreenNodeKind kind, const char *attribute) {
    return ScreenWordListHas("type children", attribute) || ScreenWordListHas(ScreenNodeAttributes(kind), attribute);
}
// The attributes a node cannot do without.
static inline const char *ScreenNodeRequires(ScreenNodeKind kind) {
    switch (kind) {
        case ScreenNodeButton: return "action icon";
        case ScreenNodeReadout: return "dataSource";
        case ScreenNodeGrid: case ScreenNodeUniformGrid: return "columns";
        case ScreenNodeList: case ScreenNodeMenu: case ScreenNodeReport: return "id dataSource";
        case ScreenNodeView: return "id";
        default: return "";
    }
}
static inline bool ScreenNodeIsBody(ScreenNodeKind kind) { return kind >= ScreenNodeGrid && kind < ScreenNodeKindCount; }
static inline bool ScreenNodeAllowsChild(ScreenNodeKind parent, ScreenNodeKind child) {
    switch (parent) {
        case ScreenNodeScreen: return child == ScreenNodeToolbar || ScreenNodeIsBody(child);
        case ScreenNodeToolbar: return child == ScreenNodeButton || child == ScreenNodeReadout;
        case ScreenNodeGrid: case ScreenNodeUniformGrid: return ScreenNodeIsBody(child);
        default: return false;
    }
}

// MARK: - Measurements

// Points. These are the same in every game; a skin changes how a control
// looks, never where it sits or how large it is.
static const double ScreenToolbarHeight = 56;
static const double ScreenToolbarDividerHeight = 1.5;
static const double ScreenToolbarDividerOpacity = 0.7;
static const double ScreenToolbarPlateOpacity = 0.9;
static const double ScreenToolbarTitleSize = 24;
static const double ScreenToolbarKickerSize = 12;
static const double ScreenToolbarButtonSize = 16;       // a button's label
static const double ScreenToolbarIconSize = 28;
static const double ScreenToolbarIconGap = 8;           // between a button's icon and its label
static const double ScreenToolbarButtonPadding = 12;    // either side of a button's content
static const double ScreenToolbarPrimaryHeight = 38;    // the primary action's filled surface
static const double ScreenToolbarFocusGap = 3;         // clearance on every edge of the focused plate
static const double ScreenToolbarReadoutHeight = 34;    // a Readout's capsule
static const double ScreenToolbarIconWidth = 48;        // a button showing its icon alone
static const double ScreenToolbarButtonGap = 8;
static const double ScreenToolbarTitleGap = 16;         // between the title and the buttons beside it
static const double ScreenBodyGap = 12;                 // under the toolbar
static const double ScreenGridGap = 20;                 // between a grid's cells
static const double ScreenReadableWidth = 760;          // "width": "readable": a centred column for forms and lists
static const double ScreenReportWidth = 720;
static const double ScreenMenuWidth = 356;              // one column of menu buttons
static const double ScreenMenuColumnWidth = 273;        // each column once there are several
static const double ScreenMenuRowHeight = 56;
static const double ScreenMenuMinimumRowHeight = 44;    // the smallest target a finger hits reliably
static const double ScreenMenuGap = 6;
enum { ScreenMenuMaximumColumns = 2 };

// What a skin's style fixes beyond colour, so both renderers draw it alike.
static inline double ScreenSkinGlowRadius(ScreenSkinStyle style) { return style == ScreenSkinHeritage ? 0 : 14; }
static const double ScreenSkinOutlineWidth = 1.5;
static const double ScreenSkinOutlineOpacity = 0.8;     // a tinted button's edge
static const double ScreenSkinTintOpacity = 0.1;        // and its fill
static const double ScreenSkinGlowOpacity = 0.6;
static const double ScreenSkinDisabledOpacity = 0.35;

// A short or narrow screen: phones and small windows tighten their content.
static inline bool ScreenIsCompact(double width, double height) { return width <= 500 || height <= 500; }

// MARK: - Solver

// Frames have their origin at the top left of the screen and y running down.
typedef struct { double x, y, width, height; } ScreenRect;
typedef struct { double top, left, bottom, right; } ScreenEdges;

// A node as the solver sees it. Nodes are in document order, so a parent
// comes before its children; the root is first with parent -1.
typedef struct {
    ScreenNodeKind kind;
    int parent;
    ScreenButtonRole role;      // Button
    int columns;                // UniformGrid
    double weight;              // a Grid child's share of the row
    bool hidden;                // bound "visible" is false: takes no room
    bool readable, scrolls, fullWidth;
    // What the renderer measured with the skin's fonts: a Button's label, a
    // Readout's whole width, a Toolbar's title.
    double contentWidth;
    ScreenRect frame;           // solved
    bool collapsed;             // solved: a Button showing its icon alone
} ScreenNode;

// The parts of a solved screen that are not nodes.
typedef struct {
    ScreenRect bar;             // the toolbar's plate, edge to edge
    ScreenRect row;             // the part of it inside the safe area, where controls go
    ScreenRect lane;            // the room left for the title
    ScreenRect body;
    bool compact;
} ScreenChrome;

static inline double ScreenMin(double a, double b) { return a < b ? a : b; }
static inline double ScreenMax(double a, double b) { return a > b ? a : b; }
static inline ScreenRect ScreenToolbarFocusFrame(ScreenRect control) {
    double gap = ScreenToolbarFocusGap;
    double height = ScreenToolbarPrimaryHeight + 2 * gap;
    return (ScreenRect){ control.x - gap, control.y + (control.height - height) / 2,
                         control.width + 2 * gap, height };
}
static inline double ScreenToolbarFocusRadius(ScreenRect frame, double cornerRadius) {
    double gap = ScreenToolbarFocusGap;
    double innerHalf = ScreenMin(frame.width, frame.height) / 2 - gap;
    return ScreenMax(0, ScreenMin(cornerRadius, innerHalf)) + gap;
}
static inline bool ScreenShows(const ScreenNode *nodes, int index, int parent) {
    return nodes[index].parent == parent && !nodes[index].hidden;
}
static inline double ScreenButtonWidth(const ScreenNode *node) {
    if (node->kind == ScreenNodeReadout) return node->contentWidth;
    if (node->collapsed || node->contentWidth <= 0) return ScreenToolbarIconWidth;
    return ScreenToolbarIconSize + ScreenToolbarIconGap + node->contentWidth + 2 * ScreenToolbarButtonPadding;
}

// The bar keeps its title whole for as long as it can: when the title and the
// labelled buttons do not fit together, ordinary actions give up their labels
// first, then the back button, and the primary action last.
static inline void ScreenToolbarSolve(ScreenNode *nodes, int count, int toolbar, ScreenChrome *chrome) {
    ScreenRect row = chrome->row;
    nodes[toolbar].frame = chrome->bar;
    int back = -1;
    for (int i = toolbar + 1; i < count; i++) {
        if (!ScreenShows(nodes, i, toolbar)) continue;
        if (back < 0 && nodes[i].kind == ScreenNodeButton && nodes[i].role == ScreenRoleBack) back = i;
    }
    double title = nodes[toolbar].contentWidth;
    for (;;) {
        double used = 0;
        int actions = 0;
        for (int i = toolbar + 1; i < count; i++) {
            if (!ScreenShows(nodes, i, toolbar)) continue;
            used += ScreenButtonWidth(&nodes[i]);
            if (i != back) actions++;
        }
        if (actions > 1) used += ScreenToolbarButtonGap * (actions - 1);
        if (title > 0) used += title + (back >= 0 ? ScreenToolbarTitleGap : 0) + (actions ? ScreenToolbarTitleGap : 0);
        if (used <= row.width) break;
        // The next button to lose its label, in the order the roles give them up.
        int next = -1;
        for (int stage = 0; stage < 3 && next < 0; stage++) {
            ScreenButtonRole wanted = stage == 0 ? ScreenRoleAction : stage == 1 ? ScreenRoleBack : ScreenRolePrimary;
            for (int i = toolbar + 1; i < count && next < 0; i++) {
                if (!ScreenShows(nodes, i, toolbar) || nodes[i].kind != ScreenNodeButton) continue;
                if (!nodes[i].collapsed && nodes[i].contentWidth > 0 && nodes[i].role == wanted) next = i;
            }
        }
        if (next < 0) break;
        nodes[next].collapsed = true;
    }
    double left = row.x, right = row.x + row.width;
    if (back >= 0) {
        double width = ScreenMin(ScreenButtonWidth(&nodes[back]), row.width);
        nodes[back].frame = (ScreenRect){ row.x, row.y, width, row.height };
        left += width;
    }
    bool any = false;
    for (int i = count - 1; i > toolbar; i--) {
        if (i == back || !ScreenShows(nodes, i, toolbar)) continue;
        double width = ScreenMin(ScreenButtonWidth(&nodes[i]), ScreenMax(0, right - left));
        if (any) right -= ScreenToolbarButtonGap;
        right = ScreenMax(left, right - width);
        nodes[i].frame = (ScreenRect){ right, row.y, width, row.height };
        any = true;
    }
    double laneLeft = back >= 0 ? left + ScreenToolbarTitleGap : row.x;
    double laneRight = any ? right - ScreenToolbarTitleGap : row.x + row.width;
    chrome->lane = (ScreenRect){ laneLeft, row.y, ScreenMax(0, laneRight - laneLeft), row.height };
}

static inline void ScreenBodySolve(ScreenNode *nodes, int count, int index, ScreenRect slot, double screenHeight, bool compact) {
    ScreenNode *node = &nodes[index];
    if (node->readable && slot.width > ScreenReadableWidth) {
        slot.x += (slot.width - ScreenReadableWidth) / 2;
        slot.width = ScreenReadableWidth;
    }
    // Scrolling content on a short screen runs under the bottom safe area to the edge.
    if (node->scrolls && compact) slot.height = ScreenMax(0, screenHeight - slot.y);
    node->frame = slot;
    if (node->kind != ScreenNodeGrid && node->kind != ScreenNodeUniformGrid) return;
    int shown = 0;
    double weights = 0;
    for (int i = index + 1; i < count; i++) {
        if (!ScreenShows(nodes, i, index)) continue;
        shown++;
        weights += ScreenMax(0, nodes[i].weight);
    }
    if (!shown) return;
    if (node->kind == ScreenNodeGrid) {
        double room = ScreenMax(0, slot.width - ScreenGridGap * (shown - 1)), x = slot.x;
        for (int i = index + 1; i < count; i++) {
            if (!ScreenShows(nodes, i, index)) continue;
            double width = weights > 0 ? room * ScreenMax(0, nodes[i].weight) / weights : room / shown;
            ScreenBodySolve(nodes, count, i, (ScreenRect){ x, slot.y, width, slot.height }, screenHeight, compact);
            x += width + ScreenGridGap;
        }
        return;
    }
    int columns = node->columns < 1 ? 1 : node->columns > shown ? shown : node->columns;
    int rows = (shown + columns - 1) / columns, cell = 0;
    double width = ScreenMax(0, slot.width - ScreenGridGap * (columns - 1)) / columns;
    double height = ScreenMax(0, slot.height - ScreenGridGap * (rows - 1)) / rows;
    for (int i = index + 1; i < count; i++) {
        if (!ScreenShows(nodes, i, index)) continue;
        ScreenRect at = { slot.x + (cell % columns) * (width + ScreenGridGap),
                          slot.y + (cell / columns) * (height + ScreenGridGap), width, height };
        ScreenBodySolve(nodes, count, i, at, screenHeight, compact);
        cell++;
    }
}

// Solves every node's frame for a screen of this size and safe area.
static inline ScreenChrome ScreenTreeSolve(ScreenNode *nodes, int count, double width, double height, ScreenEdges safe) {
    ScreenChrome chrome = { .compact = ScreenIsCompact(width, height) };
    double side = ScreenMax(ScreenMin(50, width * 0.05), ScreenMax(safe.left, safe.right) + 12);
    side = ScreenMin(side, width / 2);
    double barTop = ScreenMin(safe.top, height), barBottom = ScreenMin(height, safe.top + ScreenToolbarHeight);
    double leading = ScreenMin(width, ScreenMax(side / 2, safe.left));
    double trailing = ScreenMax(leading, width - ScreenMax(side / 2, safe.right));
    chrome.bar = (ScreenRect){ 0, 0, width, barBottom };
    chrome.row = (ScreenRect){ leading, barTop, trailing - leading, barBottom - barTop };
    chrome.lane = chrome.row;
    double bodyTop = ScreenMin(height, barBottom + ScreenBodyGap);
    double bodyBottom = ScreenMax(bodyTop, height - safe.bottom - (chrome.compact ? 8 : 16));
    double bodySide = count && nodes[0].fullWidth
        ? ScreenMin(width / 2, ScreenMax(safe.left, safe.right) + 10) : side;
    chrome.body = (ScreenRect){ bodySide, bodyTop, ScreenMax(0, width - 2 * bodySide), bodyBottom - bodyTop };
    for (int i = 0; i < count; i++) {
        nodes[i].frame = (ScreenRect){ 0, 0, 0, 0 };
        nodes[i].collapsed = false;
    }
    if (count < 1) return chrome;
    nodes[0].frame = (ScreenRect){ 0, 0, width, height };
    for (int i = 1; i < count; i++) {
        if (!ScreenShows(nodes, i, 0)) continue;
        if (nodes[i].kind == ScreenNodeToolbar) ScreenToolbarSolve(nodes, count, i, &chrome);
        else ScreenBodySolve(nodes, count, i, chrome.body, height, chrome.compact);
    }
    return chrome;
}

// MARK: - Rows

// How a number of equal rows fills a space: one column while they fit, more
// columns when they do not, and shorter rows only when the columns ran out.
typedef struct {
    double rowHeight, minimumRowHeight, gap;
    double width;               // one column's width
    double columnWidth;         // each column's once there are several
    int maximumColumns;
} ScreenRowMetrics;
typedef struct {
    int columns, rows;
    double rowHeight, columnWidth, gap, width, height;
} ScreenRowGrid;

static inline ScreenRowGrid ScreenRowsFit(int count, double width, double height, ScreenRowMetrics metrics) {
    ScreenRowGrid grid = { .gap = metrics.gap };
    if (count < 1) return grid;
    int most = count < metrics.maximumColumns ? count : metrics.maximumColumns;
    if (most < 1) most = 1;
    for (grid.columns = 1; ; grid.columns++) {
        grid.rows = (count + grid.columns - 1) / grid.columns;
        double gaps = metrics.gap * (grid.rows - 1);
        grid.rowHeight = metrics.rowHeight;
        if (grid.rows * grid.rowHeight + gaps <= height) break;
        if (grid.columns == most) {
            grid.rowHeight = ScreenMax(metrics.minimumRowHeight, (height - gaps) / grid.rows);
            break;
        }
    }
    double gaps = metrics.gap * (grid.columns - 1);
    grid.columnWidth = ScreenMax(0, ScreenMin(grid.columns > 1 ? metrics.columnWidth : metrics.width,
                                              (width - gaps) / grid.columns));
    grid.width = grid.columns * grid.columnWidth + gaps;
    grid.height = grid.rows * grid.rowHeight + metrics.gap * (grid.rows - 1);
    return grid;
}

// A row's frame. The grid is centred in `frame`, or hangs from its top when
// it is taller; cells fill a column from the top before starting the next.
static inline ScreenRect ScreenRowCell(ScreenRowGrid grid, ScreenRect frame, int index) {
    if (grid.rows < 1) return (ScreenRect){ 0, 0, 0, 0 };
    double x = frame.x + (frame.width - grid.width) / 2, y = frame.y + ScreenMax(0, frame.height - grid.height) / 2;
    return (ScreenRect){ x + (index / grid.rows) * (grid.columnWidth + grid.gap),
                         y + (index % grid.rows) * (grid.rowHeight + grid.gap), grid.columnWidth, grid.rowHeight };
}

// A Menu's buttons.
static inline ScreenRowGrid ScreenMenuFit(int count, double width, double height) {
    return ScreenRowsFit(count, width, height, (ScreenRowMetrics){
        .rowHeight = ScreenMenuRowHeight, .minimumRowHeight = ScreenMenuMinimumRowHeight, .gap = ScreenMenuGap,
        .width = ScreenMenuWidth, .columnWidth = ScreenMenuColumnWidth, .maximumColumns = ScreenMenuMaximumColumns,
    });
}

#endif
