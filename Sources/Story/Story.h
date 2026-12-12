#pragma once

#import <Foundation/Foundation.h>
#import <simd/simd.h>
#import "Shared.h"

@class ObjectiveReadout;

// MARK: - Story

// The story front end's data: who is in the cast, which rooms scenes are
// played in, the campaign's missions with their briefings and debriefs, and
// how a briefing breaks into pages. Nothing here names a character, a room
// or an asset; it all comes from the game's data, read once into the
// immutable classes below:
//
//   Story/characters.json  { "player": "<id>",
//                            "characters": { "<id>": { "name": "…", "portrait": "<art>", "faces": "left"|"right" } } }
//   Story/rooms.json       { "rooms": { "<id>": { "image": "<art>", "size": [w, h],
//                                                 "board": { "bottom": y, "height": h,
//                                                            "style": "holographic"|"blackboard" },
//                                                 "bezel": [[x, y], …] } } }
//   Campaign/campaign.json { "storyDefaults": { "officer": "<id>", "room": "<id>",
//                                               "briefingPages": ["dialogue", "situation", …] },
//                            "missions": [ { "level": "<name>", "briefing": { … }, "debrief": { … } } ] }
//
// Room coordinates are source-image pixels with y down. Foundation only, so
// the unit checks build it headless. Thread-safe; the files load once.
// Briefing and debrief text may be literal or use catalog tokens. The story
// models expand those tokens when they read the campaign.
// Classes are fine here: only the engine links this folder.

#pragma mark - Lines and steps

// Something said on screen: a briefing or debrief dialogue line, or the
// officer's commentary on a page.
//   { "speaker": "Lt. Cmdr Daro Okafor", "portrait": "Okafor", "text": "…", "channel": "…",
//     "listener": "<portrait>", "expression": "wary", "listenerExpression": "worried" }
@interface StoryLine : NSObject
@property (nonatomic, readonly) NSString *speaker, *portrait, *text;
@property (nonatomic, readonly) NSString *channel;                       // nil: the page kind's
@property (nonatomic, readonly) NSString *listener, *expression, *listenerExpression;
+ (instancetype)lineWithJSON:(NSDictionary *)json;
+ (instancetype)lineBy:(NSString *)speaker portrait:(NSString *)portrait text:(NSString *)text;
@end

// A place on the tactical map: a contact's id, or a point in the level's x/z
// plane (metres; -Z is up on the map).
//   "corvette"  or  [1200, -3400]
@interface BriefingPlace : NSObject
@property (nonatomic, readonly) NSString *identifier;                    // nil for a point
@property (nonatomic, readonly) simd_float2 position;                    // x, z; meaningful for a point
+ (instancetype)placeWithJSON:(id)json;                                  // nil when malformed
@end

// Where the map looks. A missing part keeps the map's fit-everything default.
//   { "center": "<id>" | [x, z], "span": metres }
@interface BriefingCamera : NSObject
@property (nonatomic, readonly) BriefingPlace *center;                   // nil: the middle of the action
@property (nonatomic, readonly) float span;                              // metres across the map's shorter side; 0: fit
@end

// Free text pinned to the map.
//   { "text": "…", "at": "<id>" | [x, z] }
@interface BriefingLabel : NSObject
@property (nonatomic, readonly) NSString *text;
@property (nonatomic, readonly) BriefingPlace *at;
@end

// A cue on the tactical map, or a target schematic.
//   { "caption": "…", "show": ["corvette", "escorts"], "route": ["start", "n1"],
//     "focus": "corvette", "schematic": "Engine",
//     "camera": { "center": "corvette", "span": 2500 },
//     "labels": [ { "text": "Kill zone", "at": [1200, -3400] } ],
//     "seconds": 4 }
@interface BriefingStep : NSObject
@property (nonatomic, readonly) NSString *caption, *focus;
@property (nonatomic, readonly) NSString *schematic;                     // a subsystem kind, or nil for the map
@property (nonatomic, readonly) NSArray<NSString *> *show, *route;
@property (nonatomic, readonly) BriefingCamera *camera;                  // nil: the default fit
@property (nonatomic, readonly) NSArray<BriefingLabel *> *labels;
// Autoplay: seconds to hold after the caption has been typed before the
// briefing moves on by itself. Without it the step waits for the player.
@property (nonatomic, readonly) BOOL timed;
@property (nonatomic, readonly) float seconds;
+ (instancetype)stepWithJSON:(NSDictionary *)json;
// The map lit on one thing and focused on it.
+ (instancetype)stepFocusing:(NSString *)identifier;
@end

#pragma mark - Campaign

// The scene a briefing opens with.
//   { "room": "<id>", "cast": ["<id>", …], "focus": "<map id>", "lines": [StoryLine] }
@interface BriefingScene : NSObject
@property (nonatomic, readonly) NSString *room, *focus;
@property (nonatomic, readonly) NSArray<NSString *> *cast;
@property (nonatomic, readonly) NSArray<StoryLine *> *lines;
@end

//   { "location", "stardate", "speaker", "officer", "pages": [kinds],
//     "text": [paragraphs], "intel": [lines], "steps": [BriefingStep], "dialogue": BriefingScene }
@interface MissionBriefing : NSObject
@property (nonatomic, readonly) NSString *location, *stardate;
@property (nonatomic, readonly) NSString *speaker;                       // the officer's title line
@property (nonatomic, readonly) NSString *officer;                       // a cast id
@property (nonatomic, readonly) StoryLine *launchDialogue;
@property (nonatomic, readonly) NSString *launchCaption;
@property (nonatomic, readonly) NSArray<NSString *> *pageKinds;          // nil: the campaign's default order
@property (nonatomic, readonly) NSArray<NSString *> *text, *intel;
@property (nonatomic, readonly) NSArray<BriefingStep *> *steps;
@property (nonatomic, readonly) BriefingScene *dialogue;                 // nil when there is none
@end

//   { "win": "…", "lose": "…", "room": "<id>", "dialogue": [StoryLine] }
@interface MissionDebrief : NSObject
@property (nonatomic, readonly) NSString *win, *lose, *room;
@property (nonatomic, readonly) NSArray<StoryLine *> *dialogue;
@end

// A campaign entry with the level it flies.
@interface CampaignMission : NSObject
@property (nonatomic, readonly) NSUInteger index;
@property (nonatomic, readonly) NSString *levelName, *title;
@property (nonatomic, readonly) const LevelDef *level;                   // cached for the process
@property (nonatomic, readonly) MissionBriefing *briefing;
@property (nonatomic, readonly) MissionDebrief *debrief;
// Rooms with the campaign's defaults applied.
@property (nonatomic, readonly) NSString *briefingRoom, *debriefRoom;
@end

//   "storyDefaults": { "officer": "<id>", "room": "<id>", "briefingPages": [kinds] }
@interface StoryDefaults : NSObject
@property (nonatomic, readonly) NSString *officer, *room;
@property (nonatomic, readonly) NSArray<NSString *> *briefingPages;
@end

// The campaign's missions in order. Entries whose level is missing are
// left out with a log line.
NSArray<CampaignMission *> *CampaignMissions(void);
CampaignMission *CampaignMissionAt(NSUInteger index);       // nil past the end
// The level a campaign mission flies, and back. NSNotFound for a level the
// campaign does not use.
NSString *CampaignLevelName(NSUInteger index);
// Practice levels offered from the main menu without campaign progress.
NSArray<NSString *> *FreeFlightLevels(void);

// MARK: - Progress

// The same versioned progress record is used on disk and by GameKit. Mission
// and arena records use level names so devices can run different content versions.
@interface ProgressSave : NSObject
@property (nonatomic, readonly) BOOL started;
@property (nonatomic, readonly) NSUInteger unlocked, completed;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSNumber *> *missionStars, *arenaScores;
+ (instancetype)empty;
+ (instancetype)fromData:(NSData *)data;
- (NSData *)encodedData;
- (ProgressSave *)merging:(ProgressSave *)other;
@end

// Local writes and cloud merges are serialized. Observers can use the revision
// to refresh views on their owning thread.
extern NSNotificationName const ProgressDidChange;
NSUInteger ProgressRevision(void);
ProgressSave *ProgressSnapshot(void);
ProgressSave *ProgressMerge(ProgressSave *cloud);

NSUInteger ProgressUnlockedCount(void);
BOOL ProgressHasStarted(void);
BOOL ProgressCampaignCompleted(void);
void ProgressMarkStarted(void);
NSUInteger ProgressBestStars(NSUInteger missionIndex);
NSUInteger ProgressResultStars(NSArray<ObjectiveReadout *> *results);
NSUInteger ProgressRecordResult(NSUInteger missionIndex, NSUInteger stars);
NSUInteger ProgressRecordMatch(NSString *arena, LANMatchResult result);
NSUInteger ProgressPilotScore(void);
// Where a pilot is in the campaign, as a number that rides along with their
// leaderboard score: a hash of the level they have reached, so devices with
// different content agree. 0 once the campaign is finished.
uint64_t CampaignLevelTag(NSString *level);
uint64_t ProgressCampaignTag(void);
NSUInteger CampaignIndexOfTag(uint64_t tag);                // NSNotFound for 0 or an unknown level
NSUInteger CampaignIndexOfLevel(NSString *level);
StoryDefaults *CampaignStoryDefaults(void);

// The campaign's Game Center achievements, from campaign.json:
//   "achievements": [ { "id": "<Game Center id>", "earn": "<rule>", "count": <n> } ]
// The rules are "missions" (campaign missions finished), "perfect" (missions
// at three stars) and "matchPoints" (the best points from one LAN match).
// Entries without an id, a known rule or a count are left out with a log line.
typedef NS_ENUM(NSInteger, AchievementRule) { AchievementMissions, AchievementPerfect, AchievementMatchPoints };
@interface CampaignAchievement : NSObject
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, readonly) AchievementRule rule;
@property (nonatomic, readonly) NSUInteger count;
@end
NSArray<CampaignAchievement *> *CampaignAchievements(void);
// How far a progress record has come towards each of them.
@interface AchievementProgress : NSObject
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, readonly) double percent;             // 0...100
@end
NSArray<AchievementProgress *> *ProgressAchievements(ProgressSave *save);

// The App Store rating sheet. The system draws it and shows it at most three
// times a year, so the campaign asks only after a mission is finished for the
// first time: the fifth mission for the first ask, then at least five missions
// and thirty days later, three asks in all. The record belongs to the device,
// not the campaign, so a new campaign or a cloud merge does not ask again.
typedef struct { NSInteger asks, mission, day; } RatingRecord;   // asks made; missions finished and the day at the last one
enum { RatingFirstMission = 5, RatingMissionGap = 5, RatingDayGap = 30, RatingAsks = 3 };
// Whether finishing `missions` campaign missions for the first time, on `day`
// (days since the Unix epoch), earns an ask.
BOOL RatingDue(RatingRecord record, NSInteger missions, NSInteger day);
NSInteger RatingToday(void);
RatingRecord RatingRecordLoad(void);
void RatingRecordAsked(NSInteger missions);

#pragma mark - Cast and rooms

@interface StoryCharacter : NSObject
@property (nonatomic, readonly) NSString *identifier, *name, *portrait;
@property (nonatomic, readonly) BOOL facesRight;                         // as the portrait art is drawn
@end

// The room chooses how briefing content is presented on its board.
typedef NS_ENUM(NSInteger, StoryBoardStyle) {
    StoryBoardStyleHolographic,     // default for existing rooms
    StoryBoardStyleBlackboard,
};

@interface StoryRoom : NSObject
@property (nonatomic, readonly) NSString *identifier, *image;
@property (nonatomic, readonly) simd_float2 size;                        // source pixels; 0 when unknown
@property (nonatomic, readonly) BOOL hasBoard;
@property (nonatomic, readonly) StoryBoardStyle boardStyle;
@property (nonatomic, readonly) float boardBottom, boardHeight;          // source pixels, y down
@property (nonatomic, readonly) NSUInteger bezelCount;                   // corners of the wall monitor
- (simd_float2)bezelPoint:(NSUInteger)index;
+ (instancetype)roomWithJSON:(NSDictionary *)json identifier:(NSString *)identifier;
@end

// The character the player flies as. Their portrait stands on the right.
NSString *StoryPlayer(void);
StoryCharacter *StoryCharacterNamed(NSString *identifier);   // nil if not in the cast
// Whether the portrait art looks to the right as drawn. Unknown art does.
BOOL StoryPortraitFacesRight(NSString *portrait);
StoryRoom *StoryRoomNamed(NSString *identifier);             // nil if there is no such room

#pragma mark - Briefing pages

// A page of the briefing screen: a line, plus what the monitor shows.
@interface BriefingPage : StoryLine
@property (nonatomic, readonly) BOOL dialogue;                           // a line of the opening scene
@property (nonatomic, readonly) BriefingStep *step;                      // a map cue or a schematic
@property (nonatomic, readonly) NSArray<NSString *> *readout;            // a list on the monitor
+ (instancetype)dialogueLine:(StoryLine *)line channel:(NSString *)channel;
+ (instancetype)pageBy:(StoryLine *)officer text:(NSString *)text channel:(NSString *)channel
                  step:(BriefingStep *)step readout:(NSArray<NSString *> *)readout;
@end

// Briefing text marks keywords with asterisks: "Destroy the *corvette Vesk*."
// Returns the text without the marks and the character ranges (NSValue of
// NSRange, UTF-16) that were marked. A lone asterisk, or "**", reads as one.
NSString *StoryPlainText(NSString *marked, NSArray<NSValue *> **highlights);

// `officer` is the character giving the briefing: speaker and portrait, no text.
typedef NSArray<BriefingPage *> *(^BriefingPageKind)(CampaignMission *mission, StoryLine *officer, int bonusTorpedoes);

// Page kinds by name. The engine registers dialogue, situation, tactical,
// objectives and intel; a game may add its own (or replace one) before the
// first briefing is shown.
void StoryRegisterBriefingPages(NSString *kind, BriefingPageKind build);
// The mission's pages, in the order its briefing (or storyDefaults) lists the
// kinds. Unknown kinds are skipped with a log line; the level validator
// rejects them.
// A single page of orders for campaigns with a short introduction.
BriefingPage *StoryLaunchBriefing(CampaignMission *mission, int bonusTorpedoes);
NSArray<BriefingPage *> *StoryBriefingPages(CampaignMission *mission);
NSArray<BriefingPage *> *StoryBriefingPagesWithBonus(CampaignMission *mission, int bonusTorpedoes);
NSArray<BriefingPage *> *StoryBriefingPagesOfKinds(CampaignMission *mission, NSArray<NSString *> *kinds);
// Names of the registered kinds, for validation.
NSArray<NSString *> *StoryBriefingPageKinds(void);
