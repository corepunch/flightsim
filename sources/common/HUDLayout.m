#import "Common.h"

// Layouts are untrusted ASCII. Parse once on a configstring change, then use
// fixed-size commands and stat indexes in the frame loop.
static char *Token(char **cursor) {
    char *word;
    while ((word = strsep(cursor, " \t\r\n")) && !*word) {}
    return word;
}

static BOOL Number(char **cursor, int low, int high, int *out) {
    char *word = Token(cursor), *end;
    if (!word) return NO;
    long n = strtol(word, &end, 10);
    if (end == word || *end || n < low || n > high) return NO;
    *out = (int)n;
    return YES;
}

static BOOL ReadText(char **cursor, HUDText *text) {
    if (!*cursor) return NO;
    char *start = *cursor + strspn(*cursor, " \t\r\n");
    if (*start == '"') {
        char *end = strchr(++start, '"');
        if (!end || (end[1] && !strchr(" \t\r\n", end[1]))) return NO;
        *end = 0;
        *cursor = end + 1;
    } else {
        start = Token(cursor);
    }
    if (!start || !*start || strlen(start) >= sizeof(text->literal)) return NO;
    strcpy(text->literal, start);
    return YES;
}

NSString *HUDTextValue(const HUDText *text, const int16_t *stats, NSArray<NSString *> *configStrings) {
    if (text->kind == HUDString) return L10nExpand(@(text->literal));
    int value = HUDValue(text->draw, 0, stats);
    if (text->kind == HUDNumber) return @(value).stringValue;
    if (value < 0 || value >= (int)configStrings.count || value >= MAX_CONFIGSTRINGS) return @"";
    return L10nExpand(configStrings[value]);
}

BOOL HUDCompile(NSString *source, const HUDWidgetSpec *widgets, int count, HUDProgram *out) {
    static const char *anchors[] = {
        "native", "center", "readout", "top_left", "top_right", "bottom_left", "bottom_right", "bottom", "top"
    };
    char text[1025], *cursor = text, *word;
    if (!source.length || source.length >= sizeof(text) || count > HUDMaxWidgets ||
        ![source getCString:text maxLength:sizeof(text) encoding:NSASCIIStringEncoding] ||
        strlen(text) != source.length) return NO;
    HUDProgram result = {0};
    HUDCommand state = { .present = YES, .condition = -1 };
    BOOL haveWidget = NO, pending = NO;
    while ((word = Token(&cursor))) {
        if (!strcmp(word, "at")) {
            char *name = Token(&cursor);
            if (!name || pending) return NO;
            int i = 0;
            while (i < (int)(sizeof(anchors) / sizeof(*anchors)) && strcmp(anchors[i], name)) i++;
            if (i == sizeof(anchors) / sizeof(*anchors) ||
                !Number(&cursor, -2048, 2048, &state.x) || !Number(&cursor, -2048, 2048, &state.y)) return NO;
            state.anchor = (HUDAnchor)i;
            pending = YES;
        } else if (!strcmp(word, "if")) {
            if (state.condition >= 0 || !Number(&cursor, 0, MAX_STATS - 1, &state.condition)) return NO;
        } else if (!strcmp(word, "endif")) {
            if (state.condition < 0 || pending) return NO;
            state.condition = -1;
        } else if (!strcmp(word, "string") || !strcmp(word, "num") || !strcmp(word, "stat_string")) {
            if (result.textCount == HUDMaxText) return NO;
            HUDText *text = &result.text[result.textCount++];
            text->draw = state;
            if (!strcmp(word, "string")) {
                text->kind = HUDString;
                if (!ReadText(&cursor, text)) return NO;
            } else {
                text->kind = !strcmp(word, "num") ? HUDNumber : HUDStatString;
                if (!Number(&cursor, 0, MAX_STATS - 1, &text->draw.stats[0])) return NO;
            }
            haveWidget = YES;
            pending = NO;
        } else {
            int i = 0;
            while (i < count && strcmp(widgets[i].name, word)) i++;
            if (i == count || result.commands[i].present || widgets[i].operands > 2) return NO;
            HUDCommand command = state;
            for (int j = 0; j < widgets[i].operands; j++)
                if (!Number(&cursor, 0, MAX_STATS - 1, &command.stats[j])) return NO;
            result.commands[i] = command;
            haveWidget = YES;
            pending = NO;
        }
    }
    if (!haveWidget || pending || state.condition >= 0) return NO;
    *out = result;
    return YES;
}

BOOL FlightHUDCompile(NSString *source, HUDProgram *out) {
    static const HUDWidgetSpec widgets[FlightHUDCount] = {
        [HUDForward] = {"forward"}, [HUDRear] = {"rear"}, [HUDInstruments] = {"instruments"},
        [HUDHull] = {"hull"}, [HUDShield] = {"shield"}, [HUDLaser] = {"laser"},
        [HUDThrust] = {"thrust"}, [HUDBoost] = {"boost"}, [HUDAmmo] = {"ammo", 2},
        [HUDSight] = {"sight"}, [HUDTargets] = {"targets"}, [HUDStatus] = {"status"},
        [HUDInput] = {"input"}, [HUDScore] = {"score", 2}, [HUDObjectives] = {"objectives"},
        [HUDDestroyed] = {"destroyed"}, [HUDRespawn] = {"respawn"}
    };
    HUDProgram result;
    if (!HUDCompile(source, widgets, FlightHUDCount, &result) ||
        (result.commands[HUDDestroyed].present && result.commands[HUDRespawn].present)) return NO;
    *out = result;
    return YES;
}

CGPoint HUDPosition(HUDCommand command, CGRect safe, CGPoint nativePoint, CGPoint readout) {
    CGPoint p = nativePoint;
    switch (command.anchor) {
        case HUDAnchorNative: break;
        case HUDAnchorReadout: p = readout; break;
        case HUDAnchorCenter: p = RectCenter(safe); break;
        case HUDAnchorTopLeft: p = CGPointMake(CGRectGetMinX(safe), CGRectGetMaxY(safe)); break;
        case HUDAnchorTopRight: p = CGPointMake(CGRectGetMaxX(safe), CGRectGetMaxY(safe)); break;
        case HUDAnchorBottomLeft: p = safe.origin; break;
        case HUDAnchorBottomRight: p = CGPointMake(CGRectGetMaxX(safe), CGRectGetMinY(safe)); break;
        case HUDAnchorBottom: p = CGPointMake(CGRectGetMidX(safe), CGRectGetMinY(safe)); break;
        case HUDAnchorTop: p = CGPointMake(CGRectGetMidX(safe), CGRectGetMaxY(safe)); break;
    }
    return PointAdd(p, CGPointMake(command.x, command.y));
}
