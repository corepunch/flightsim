#import "CityGround.h"
#import "../native/CityNative.h"

void LCCityMember(LCMeshBatch *batch, simd_float3 a, simd_float3 b, float half, int slot, BOOL capped) {
    simd_float3 up = {0,1,0};
    if (simd_distance(a,b)<=0.01f) return;
    simd_float3 axis = simd_normalize(b-a);
    simd_float3 u = fabsf(axis.y)>0.99f ? (simd_float3){1,0,0} : simd_normalize(simd_cross(axis,up));
    simd_float3 v = simd_cross(axis,u);
    simd_float3 normals[] = {u,v,-u,-v};
    for (int i = 0; i < 4; ++i) {
        simd_float3 n = normals[i], w = simd_cross(axis,n)*half;
        simd_float3 points[] = {a-w,a+w,b+w,b-w};
        for (int j = 0; j < 4; ++j) {
            simd_float3 p = points[j]+n*half;
            [batch vertex:p normal:n uv:LCXZ(p)+(simd_float2){0,p.y} light:1];
        }
        [batch quad:slot];
    }
    if (capped) {
        for (int i = 0; i < 2; ++i) {
            simd_float3 p = i ? b : a, n = i ? axis : -axis, w = simd_cross(n,u);
            simd_float3 d[] = {u+w,w-u,-u-w,u-w};
            for (int j = 0; j < 4; ++j) {
                simd_float3 q = p+d[j]*half;
                [batch vertex:q normal:n uv:LCXZ(q)+(simd_float2){0,q.y} light:1];
            }
            [batch quad:slot];
        }
    }
}

BOOL LCRoadStampRead(LCCityReader *reader, LCRoadStamp *stamp) {
    stamp->slot = LCCityByte(reader);
    stamp->center = LCCityPoint(reader);
    stamp->u = LCCityPoint(reader);
    stamp->v = LCCityPoint(reader);
    float u2 = simd_length_squared(stamp->u), v2 = simd_length_squared(stamp->v);
    if (reader->failed || (stamp->slot!=46 && stamp->slot!=47 && !LCRoadStampIsHardware(stamp->slot) && !LCRoadStampIsYard(stamp->slot)) || !isfinite(u2) || !isfinite(v2) || u2<=0 || v2<=0 ||
        !LCInside(stamp->center,(simd_float2){-9999,-9999},(simd_float2){9999,9999})) return NO;
    simd_float2 radius = (simd_abs(stamp->u)/u2+simd_abs(stamp->v)/v2)*0.5f;
    stamp->low = stamp->center-radius;
    stamp->high = stamp->center+radius;
    return YES;
}
BOOL LCRoadStampDecode(NSData *data, LCRoadStamp *stamp) {
    LCCityReader reader = LCCityRead(data);
    return LCRoadStampRead(&reader,stamp) && reader.offset==reader.length;
}
void LCRoadStampDraw(LCRoadStamp stamp, LCCityTriangle triangle, LCMeshBatch *batch, float (^light)(simd_float2)) {
    typedef struct { simd_float3 p; simd_float2 uv; float light; } Corner;
    simd_float3 corners[] = {triangle.a,triangle.b,triangle.c};
    Corner ring[8], next[8];
    int count = 3;
    for (int i = 0; i < count; ++i) {
        simd_float2 p = LCXZ(corners[i]), d = p-stamp.center;
        ring[i] = (Corner){corners[i],(simd_float2){simd_dot(d,stamp.u),simd_dot(d,stamp.v)}+0.5f,light(p)};
    }
    for (int axis = 0; axis < 2; ++axis) for (int edge = 0; edge <= 1; ++edge) {
        int n = 0;
        Corner a = ring[count-1];
        for (int i = 0; i < count; ++i) {
            Corner b = ring[i];
            float da = a.uv[axis]-edge, db = b.uv[axis]-edge;
            if (da*db < 0) {
                float f = da/(da-db);
                next[n++] = (Corner){a.p+(b.p-a.p)*f,a.uv+(b.uv-a.uv)*f,a.light+(b.light-a.light)*f};
            }
            if (edge ? db<=0 : db>=0) next[n++] = b;
            a = b;
        }
        if (n < 3) return;
        memcpy(ring,next,n*sizeof(*ring));
        count = n;
    }
    float liftMetres=LCRoadStampIsHardware(stamp.slot)?.014f:
        LCRoadStampIsYard(stamp.slot)?(LCRoadStampIsRepair(stamp.slot)?.007f:stamp.slot==LCMeshYardDust?.009f:.011f):
        0.007f+(stamp.slot-46)*0.002f;
    simd_float3 lift = {0,liftMetres,0};
    simd_float3 normal = simd_normalize(simd_cross(triangle.b-triangle.a,triangle.c-triangle.a));
    simd_float2 size = {1/simd_length(stamp.u),1/simd_length(stamp.v)};
    // The clipped polygon is convex. Reuse its corners in the original fan order.
    uint32_t first = batch.vertexCount;
    for (int i = 0; i < count; ++i) {
        Corner corner = ring[i];
        float ao = corner.light;
        simd_float4 color = LCRoadStampIsRepair(stamp.slot) ? (simd_float4){ao,size.x,size.y,1} : (simd_float4){ao,ao,ao,1};
        [batch vertex:corner.p+lift normal:normal uv:corner.uv color:color];
    }
    for (int i = 2; i < count; ++i) {
        [batch triangle:stamp.slot a:first b:first+i-1 c:first+i];
    }
}

enum {
    RoadSpeed = 0, RoadCrossing = -1, RoadParking = -2, RoadSignal = -3, RoadYield = -4,
    RoadStop = -5, RoadNoEntry = -6, RoadRoundabout = -7, RoadStreet = -8, RoadRegulatory = -9,
    RoadPedestrian = -10, RoadTwo = -11, RoadFour = -12, RoadCluster = -13, RoadStreetlight = -14,
    RoadFive = -15, RoadSingle = -16, RoadGuide = -17,
};
typedef struct { simd_float3 base, right, normal; } RoadBoard;

static simd_float3 BoardPoint(RoadBoard board, simd_float2 p, float depth) {
    return board.base+board.right*p.x+board.normal*depth+(simd_float3){0,p.y,0};
}
static void BoardPlate(LCMeshBatch *batch, RoadBoard board, int slot, const simd_float2 *points, int count, float depth) {
    for (int i = 2; i < count; ++i) {
        simd_float2 triangle[] = {points[0],points[i-1],points[i]};
        for (int j = 0; j < 3; ++j)
            [batch vertex:BoardPoint(board,triangle[j],depth) normal:board.normal uv:triangle[j] light:1];
        [batch triangle:slot];
    }
}
static void BoardRect(LCMeshBatch *batch, RoadBoard board, int slot, float x, float y, float w, float h, float depth) {
    simd_float2 points[] = {{x-w/2,y-h/2},{x+w/2,y-h/2},{x+w/2,y+h/2},{x-w/2,y+h/2}};
    BoardPlate(batch,board,slot,points,4,depth);
}
static void BoardDisc(LCMeshBatch *batch, RoadBoard board, int slot, float x, float y, float radius, float depth, int sides, float angle) {
    simd_float2 points[16];
    for (int i = 0; i < sides; ++i) {
        float t = i*2*(float)M_PI/sides+angle;
        points[i] = (simd_float2){x+radius*cosf(t),y+radius*sinf(t)};
    }
    BoardPlate(batch,board,slot,points,sides,depth);
}
static void BoardSides(LCMeshBatch *batch, RoadBoard board, int slot, float width, float depth, float lower, float upper) {
    simd_float2 corners[] = {{-width,depth},{width,depth},{width,-depth},{-width,-depth}};
    for (int i = 0; i < 4; ++i) {
        simd_float2 a = corners[(i+3)%4], b = corners[i];
        simd_float3 n = simd_normalize(board.right*(a.y-b.y)+board.normal*(b.x-a.x));
        simd_float3 points[] = {{a.x,lower,a.y},{b.x,lower,b.y},{b.x,upper,b.y},{a.x,upper,a.y}};
        for (int v = 0; v < 4; ++v) {
            simd_float2 p = {points[v].x,points[v].y};
            [batch vertex:BoardPoint(board,p,points[v].z) normal:n uv:p light:1];
        }
        [batch quad:slot];
    }
}
static void BoardPrint(LCMeshBatch *batch, RoadBoard board, NSString *line, float y, float width, float height, float shade) {
    NSString *symbols = @"←↑→↔↙ÉÈÊËÀÂÇÎÏÔÙÛ";
    float step = fminf(width/MAX(1,line.length),height*0.59f), size = fminf(height,step*2.15f);
    simd_float2 uv[] = {{0,1},{1,1},{1,0},{0,0}};
    for (NSUInteger i = 0; i < line.length; ++i) {
        unichar c = [line characterAtIndex:i];
        if (c <= 32) continue;
        NSRange symbol = [symbols rangeOfString:[NSString stringWithCharacters:&c length:1]];
        NSInteger n = symbol.location == NSNotFound ? (c >= 32 && c <= 126 ? c : '?')-32 : symbol.location+95;
        simd_float2 cell = {n%16,n/16};
        float x = step*((float)i-(line.length-1)*0.5f);
        for (int v = 0; v < 4; ++v) {
            simd_float2 p = {x+(uv[v].x-0.5f)*step*1.48f,y+(0.5f-uv[v].y)*size};
            [batch vertex:BoardPoint(board,p,0.138f) normal:board.normal uv:(cell+uv[v])/(simd_float2){16,7} light:shade];
        }
        [batch quad:LCMeshLetters];
    }
}
void LCRoadLabel(LCMeshBatch *batch,simd_float3 center,simd_float3 right,simd_float3 normal,
                 NSString *line,float width,float height) {
    // BoardPrint's original depth is the road-sign face offset. Compensate
    // for it so the caller supplies the true desired world-space print plane.
    RoadBoard board={center-normal*.138f,right,normal};
    BoardPrint(batch,board,line,0,width,height,1);
}
static simd_float2 Radial(float angle, float radius) {
    return (simd_float2){cosf(angle)*radius,2.36f+sinf(angle)*radius};
}
@implementation LCRoadFace
+ (instancetype)read:(LCCityReader *)r pole:(simd_float2)pole extended:(BOOL)extended reach:(float)reach {
    LCRoadFace *face = [self new];
    face->_target = extended ? LCCityPoint(r) : pole;
    simd_float2 travel = LCCityPoint(r);
    int code = (int16_t)LCCityShort(r);
    int count = extended ? LCCityShort(r) : 0;
    if (r->failed || code < -17 || code == 0 || code > 199 || count > 1024 ||
        !(fabsf(simd_length(travel)-1)<0.01f) || !(simd_distance(face.target,pole)<reach)) return nil;
    const void *bytes = LCCityTake(r,count);
    if (!bytes) return nil;
    NSString *text = [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
    if (!text) return nil;
    face->_kind = MIN(0,code);
    face->_label = code > 0 ? [@(code) stringValue] : text;
    face->_right = (simd_float3){-travel.y,0,travel.x};
    face->_normal = (simd_float3){-travel.x,0,-travel.y};
    return face;
}
+ (instancetype)signalAt:(simd_float2)position travel:(simd_float2)travel stage:(NSInteger)stage {
    LCRoadFace *face = [self new];
    face->_target = position;
    face->_label = @"";
    face->_kind = stage < 0 ? RoadPedestrian : RoadSignal;
    face->_right = (simd_float3){-travel.y,0,travel.x};
    face->_normal = (simd_float3){-travel.x,0,-travel.y};
    return face;
}
- (NSInteger)sections {
    switch (_kind) {
        case RoadSingle: return 1;
        case RoadTwo: return 2;
        case RoadSignal: return 3;
        case RoadFour: return 4;
        case RoadCluster: case RoadFive: return 5;
        default: return 0;
    }
}
- (float)height { return _kind == RoadStreet ? 0.48f : _kind == RoadGuide ? 0.98f : 0.84f; }
- (LCRoadFace *)alignedWith:(simd_float2)arm {
    if (simd_length(arm)<=0.99f || fabsf(simd_dot(arm,LCXZ(_normal)))>=0.5f) return self;
    simd_float2 u = simd_dot(arm,LCXZ(_right))>0 ? arm : -arm;
    LCRoadFace *face = [LCRoadFace new];
    face->_kind = _kind;
    face->_label = _label;
    face->_target = _target;
    face->_right = (simd_float3){u.x,0,u.y};
    face->_normal = (simd_float3){-u.y,0,u.x};
    return face;
}
- (void)draw:(LCMeshBatch *)batch center:(simd_float3)center maxWidth:(float)maxWidth {
    RoadBoard board = {center-(simd_float3){0,2.36f,0},_right,_normal};
    const int red=38, white=39, blue=40, black=41;
    switch (_kind) {
        case RoadCrossing:
            BoardRect(batch,board,blue,0,2.36f,0.74f,0.74f,0.083f);
            BoardDisc(batch,board,white,0,2.34f,0.36f,0.099f,3,M_PI_2);
            BoardDisc(batch,board,black,0,2.45f,0.039f,0.114f,8,0);
            BoardRect(batch,board,black,0,2.34f,0.048f,0.14f,0.114f);
            for (float x = -0.05f; x <= 0.05f; x += 0.10f) {
                simd_float2 leg[] = {{0,2.3f},{x,2.21f},{1.6f*x,2.21f},{0.6f*x,2.3f}};
                BoardPlate(batch,board,black,leg,4,0.115f);
            }
            break;
        case RoadParking:
            BoardRect(batch,board,blue,0,2.36f,0.62f,0.62f,0.084f);
            BoardPrint(batch,board,@"P",2.36f,0.5f,0.58f,1);
            break;
        case RoadSignal: case RoadTwo: case RoadFour: case RoadCluster: case RoadFive: case RoadSingle: {
            BOOL cluster = _kind == RoadCluster;
            int count = cluster ? 3 : (int)self.sections;
            float h = count*0.34f+0.12f, w = cluster ? 0.94f : 0.46f;
            BoardSides(batch,board,black,w/2,0.13f,2.36f-h/2,2.36f+h/2);
            BoardRect(batch,board,black,0,2.36f,w,h,-0.13f);
            BoardRect(batch,board,black,0,2.36f,w,h,0.13f);
            for (int i = 0; i < count; ++i) {
                float y = 2.36f+(count-1)*0.17f-i*0.34f;
                int slot = i==0 && count>2 ? 42 : 43+(count-i)%2;
                if (cluster && i>0) {
                    BoardDisc(batch,board,slot,-0.19f,y,0.135f,0.146f,12,0);
                    BoardDisc(batch,board,slot,0.19f,y,0.135f,0.146f,12,0);
                } else BoardDisc(batch,board,slot,0,y,0.135f,0.146f,12,0);
                simd_float2 hood[] = {{-0.15f,0.14f},{-0.15f,0.32f},{0.15f,0.32f},{0.15f,0.14f}};
                for (int j = 0; j < 4; ++j) {
                    simd_float2 p = hood[j];
                    [batch vertex:BoardPoint(board,(simd_float2){p.x,y+0.15f},p.y) normal:(simd_float3){0,1,0} uv:p light:1];
                }
                [batch quad:black];
            }
            break;
        }
        case RoadPedestrian:
            BoardSides(batch,board,black,0.33f,0.125f,2.09f,2.63f);
            BoardRect(batch,board,black,0,2.36f,0.66f,0.54f,0.126f);
            BoardRect(batch,board,black,0,2.36f,0.66f,0.54f,-0.126f);
            BoardRect(batch,board,LCMeshHand,-0.13f,2.34f,0.13f,0.15f,0.134f);
            for (int i = 0; i < 4; ++i) BoardRect(batch,board,LCMeshHand,i*0.034f-0.18f,2.47f,0.023f,0.12f,0.134f);
            BoardDisc(batch,board,LCMeshWalk,0.13f,2.49f,0.04f,0.134f,8,0);
            BoardRect(batch,board,LCMeshWalk,0.13f,2.38f,0.06f,0.13f,0.134f);
            for (int side = -1; side <= 1; side += 2) {
                float x = 0.13f+0.07f*side;
                simd_float2 leg[] = {{0.11f,2.33f},{x-0.02f,2.21f},{x+0.02f,2.21f},{0.15f,2.33f}};
                BoardPlate(batch,board,LCMeshWalk,leg,4,0.134f);
            }
            break;
        case RoadStreet: case RoadRegulatory: case RoadGuide: {
            BOOL street = _kind == RoadStreet, guide = _kind == RoadGuide;
            float height = self.height, width = street ? simd_clamp(_label.length*0.17f+0.22f,1.1f,maxWidth) : guide ? 1.35f : 0.78f;
            BoardRect(batch,board,white,0,2.36f,width,height,0.10f);
            BoardRect(batch,board,street ? 50 : guide ? blue : black,0,2.36f,width-0.04f,height-0.04f,0.112f);
            if (street) BoardPrint(batch,board,_label,2.36f,width-0.16f,0.38f,1);
            else {
                if (!guide) BoardRect(batch,board,white,0,2.36f,width-0.066f,height-0.066f,0.122f);
                NSMutableArray<NSString *> *lines = [NSMutableArray array];
                NSMutableString *line = [NSMutableString string];
                for (NSString *word in [_label componentsSeparatedByString:@" "]) {
                    if (!word.length) continue;
                    if (line.length && line.length+word.length > (guide ? 16 : 9)) {
                        [lines addObject:[line copy]];
                        [line setString:@""];
                    }
                    if (line.length) [line appendString:@" "];
                    [line appendString:word];
                }
                [lines addObject:line];
                float step = fminf(0.21f,(height-0.12f)/lines.count);
                for (NSUInteger i = 0; i < lines.count; ++i)
                    BoardPrint(batch,board,lines[i],2.36f+step*((lines.count-1)*0.5f-i),width-0.13f,step*1.32f,guide ? 1 : 0.06f);
            }
            break;
        }
        case RoadYield:
            BoardDisc(batch,board,red,0,2.36f,0.51f,0.084f,3,-M_PI_2);
            BoardDisc(batch,board,white,0,2.36f,0.36f,0.10f,3,-M_PI_2);
            break;
        case RoadStop:
            BoardDisc(batch,board,white,0,2.36f,0.42f,0.084f,8,M_PI/8);
            BoardDisc(batch,board,red,0,2.36f,0.385f,0.10f,8,M_PI/8);
            BoardPrint(batch,board,@"STOP",2.36f,0.68f,0.32f,1);
            break;
        case RoadNoEntry:
            BoardDisc(batch,board,red,0,2.36f,0.36f,0.084f,16,0);
            BoardRect(batch,board,white,0,2.36f,0.54f,0.116f,0.10f);
            break;
        case RoadRoundabout:
            BoardDisc(batch,board,blue,0,2.36f,0.36f,0.084f,16,0);
            for (int i = 0; i < 3; ++i) {
                float t = i*2*(float)M_PI/3;
                for (int j = 0; j < 5; ++j) {
                    float a = t+j*0.29f, b = a+0.29f;
                    simd_float2 strip[] = {Radial(a,0.23f),Radial(b,0.23f),Radial(b,0.17f),Radial(a,0.17f)};
                    BoardPlate(batch,board,white,strip,4,0.10f);
                }
                simd_float2 tip[] = {Radial(t+1.40f,0.29f),Radial(t+1.97f,0.20f),Radial(t+1.40f,0.11f)};
                BoardPlate(batch,board,white,tip,3,0.102f);
            }
            break;
        case RoadSpeed:
            BoardRect(batch,board,black,0,2.36f,0.66f,0.84f,0.083f);
            BoardRect(batch,board,white,0,2.36f,0.615f,0.795f,0.096f);
            BoardPrint(batch,board,@"SPEED",2.63f,0.54f,0.18f,0.04f);
            BoardPrint(batch,board,@"LIMIT",2.49f,0.54f,0.18f,0.04f);
            BoardPrint(batch,board,_label,2.20f,0.50f,0.38f,0.04f);
            break;
    }
}
@end

@implementation LCRoadSign {
    NSArray<LCRoadFace *> *_faces;
}
+ (instancetype)read:(LCCityReader *)r extended:(BOOL)extended {
    float x = LCCityFloat(r), y = LCCityFloat(r), z = LCCityFloat(r);
    int count = extended ? LCCityShort(r) : 1;
    if (r->failed || !isfinite(x) || !isfinite(y) || !isfinite(z) || count < 1 || count > 64) return nil;
    LCRoadSign *sign = [self new];
    sign->_base = (simd_float3){x,y,z};
    NSMutableArray *faces = [NSMutableArray arrayWithCapacity:count];
    for (int i = 0; i < count; ++i) {
        LCRoadFace *face = [LCRoadFace read:r pole:(simd_float2){x,z} extended:extended reach:36];
        if (!face) return nil;
        if (face.kind == RoadStreetlight && !sign->_streetlight) sign->_streetlight = face;
        [faces addObject:face];
    }
    sign->_faces = faces;
    return sign;
}
- (void)draw:(LCMeshBatch *)batch {
    simd_float3 up = {0,1,0};
    simd_float2 pole = LCXZ(_base), span = {0};
    NSMutableArray<LCRoadFace *> *heads = [NSMutableArray array];
    BOOL pedestrian = NO;
    for (LCRoadFace *face in _faces) {
        if (face.sections) {
            [heads addObject:face];
            if (simd_distance_squared(face.target,pole) >= simd_length_squared(span)) span = face.target-pole;
        }
        if (face.kind == RoadPedestrian) pedestrian = YES;
    }
    BOOL mast = heads.count != 0;
    float top = mast ? 6.8f : 2.45f;
    simd_float3 arm = {span.x,0,span.y};
    if (simd_length(span)>0.6f) {
        simd_float3 end = _base+arm;
        LCCityMember(batch,_base+up*6.7f,end+up*6.7f,0.10f,7,NO);
        LCCityMember(batch,_base+up*5.2f,end+up*5.2f,0.065f,7,NO);
        LCCityMember(batch,end+up*5.2f,end+up*6.7f,0.07f,7,NO);
    }
    simd_float2 along = simd_length(span)>0.6f ? simd_normalize(span) : (simd_float2){0};
    float gap = heads.count ? INFINITY : 0;
    for (LCRoadFace *head in heads) gap = fminf(gap,simd_dot(head.target-pole,along));
    simd_float3 bracket = _base+(simd_float3){along.x,0,along.y}*fminf(1.55f,gap/2);
    NSMutableSet *blades = [NSMutableSet set], *rules = [NSMutableSet set];
    simd_float3 rows[64];
    int rowCount = 0;
    BOOL bracketInstalled = NO;
    for (LCRoadFace *face in _faces) {
        if (face.kind == RoadStreetlight) continue;
        simd_float2 d = face.target-pole, normal = LCXZ(face.normal);
        simd_float3 target = _base+(simd_float3){d.x,0,d.y};
        if (face.sections) {
            float t = simd_clamp(simd_dot(d,span)/fmaxf(0.01f,simd_length_squared(span)),0,1);
            simd_float3 anchor = _base+arm*t;
            LCCityMember(batch,anchor+up*6.7f,target+up*6.7f,0.075f,7,NO);
            LCCityMember(batch,target+up*6.7f,target+up*6.2f,0.055f,7,NO);
            [[face alignedWith:along] draw:batch center:target+up*5.95f maxWidth:2.65f];
        } else if (face.kind == RoadPedestrian) {
            LCCityMember(batch,_base+up*2.35f,target+up*2.35f,0.055f,7,NO);
            [face draw:batch center:target+up*2.35f+face.normal*0.17f maxWidth:2.65f];
        } else {
            NSMutableSet *parallel = face.kind == RoadStreet ? blades : rules;
            NSValue *direction = HBox(normal);
            if ((face.kind == RoadStreet || face.kind == RoadRegulatory) && gap>2.45f &&
                fabsf(simd_dot(along,normal))<0.5f && ![parallel containsObject:direction]) {
                [parallel addObject:direction];
                LCRoadFace *board = [face alignedWith:along];
                float level = face.kind == RoadStreet ? 6.38f : 5.68f;
                if (!bracketInstalled) {
                    LCCityMember(batch,bracket+up*5.2f,bracket+up*6.7f,0.049f,7,NO);
                    bracketInstalled = YES;
                }
                [board draw:batch center:bracket+up*level+board.normal*0.05f maxWidth:fminf(2.46f,gap-0.64f)];
            } else {
                float height = face.height, y = pedestrian ? 3.05f : 2.36f-height/2;
                for (int i = 0; i < rowCount; ++i)
                    if (simd_dot(LCXZ(rows[i]),normal)>-0.99f) y = fmaxf(y,rows[i].y);
                rows[rowCount++] = (simd_float3){normal.x,y+height+0.06f,normal.y};
                float level = y+height/2;
                top = fmaxf(top,level+0.05f);
                [face draw:batch center:_base+up*level+face.normal*(mast ? 0.075f : 0) maxWidth:2.65f];
            }
        }
    }
    if (!_streetlight) LCCityMember(batch,_base-up*0.15f,_base+up*top,mast ? 0.11f : 0.055f,mast ? 7 : 11,NO);
}
@end

// MARK: - Highway wayfinding
static BOOL WayfindingNumber(id v,float *out) {
    if (![v isKindOfClass:NSNumber.class]) return NO;
    *out=[v floatValue];return isfinite(*out);
}
static BOOL WayfindingPoint(id value,simd_float3 *point) {
    if (![value isKindOfClass:NSArray.class] || [value count]!=3) return NO;
    float p[3];for(int i=0;i<3;i++) if (!WayfindingNumber(value[i],&p[i])) return NO;
    *point=(simd_float3){p[0],p[1],p[2]};return YES;
}
static BOOL WayfindingText(id lines,NSUInteger count,NSUInteger chars) {
    if (![lines isKindOfClass:NSArray.class] || [lines count]<1 || [lines count]>count) return NO;
    NSCharacterSet *valid=[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 /-."];
    for (id line in lines) if (![line isKindOfClass:NSString.class] || ![line length] || [line length]>chars ||
        [line rangeOfCharacterFromSet:valid.invertedSet].location!=NSNotFound) return NO;
    return YES;
}
static NSString *WayfindingArrow(id kind) {
    if ([kind isEqual:@"straight"]) return @"↑";
    if ([kind isEqual:@"exit"]) return @"→";
    if ([kind isEqual:@"straight-exit"]) return @"↑  →";
    if ([kind isEqual:@"left"]) return @"←";
    return nil;
}
static const float GuidePanelHeight=2.22f,GuideBeam=8.24f,GuideTop=8.95f,GuideCenter=6.97f;

@implementation LCWayfinding {
    NSString *_kind;
    NSArray<NSDictionary *> *_panels;
    NSArray<NSString *> *_lines;
    NSString *_arrow;
    NSInteger _limit;
}
+ (instancetype)read:(id)record {
    if (![record isKindOfClass:NSDictionary.class]) return nil;
    LCWayfinding *sign=[self new];
    if (!WayfindingPoint(record[@"center"],&sign->_center) || !LCJSONPoint(record[@"travel"],&sign->_travel) ||
        fabsf(simd_length(sign->_travel)-1)>.001f || !WayfindingNumber(record[@"width"],&sign->_width) ||
        !WayfindingNumber(record[@"offset"],&sign->_offset) || sign->_width<4.5f || sign->_width>20 ||
        sign->_offset<sign->_width/2-.6f || sign->_offset>sign->_width/2+1.2f) return nil;
    sign->_kind=record[@"kind"];
    if (![@[@"gantry",@"guide",@"speed",@"yield"] containsObject:sign->_kind ?: NSNull.null]) return nil;
    BOOL overhead=[sign->_kind isEqual:@"gantry"];
    id bases=record[@"bases"];
    if (![bases isKindOfClass:NSArray.class] || [bases count]!=(overhead?2:1)) return nil;
    for (id base in bases) {float y;if(!WayfindingNumber(base,&y) || y<sign->_center.y-.7f || y>sign->_center.y+5.f)return nil;}
    sign->_bases=bases;
    if (overhead) {
        id panels=record[@"panels"];
        if (![panels isKindOfClass:NSArray.class] || [panels count]<1 || [panels count]>3) return nil;
        float end=-sign->_width/2, min=-(sign->_width/2),max=sign->_width/2;
        for (id panel in panels) {
            float offset,width;
            if (![panel isKindOfClass:NSDictionary.class] || !WayfindingNumber(panel[@"offset"],&offset) ||
                !WayfindingNumber(panel[@"width"],&width) || width<2.6f || width>10 || offset-width/2<min ||
                offset+width/2>max || offset-width/2<end || !WayfindingText(panel[@"lines"],2,24) || !WayfindingArrow(panel[@"arrow"])) return nil;
            end=offset+width/2;
        }
        sign->_panels=panels;
    } else if ([sign->_kind isEqual:@"guide"]) {
        if (!WayfindingText(record[@"lines"],2,20) || !(sign->_arrow=WayfindingArrow(record[@"arrow"]))) return nil;
        sign->_lines=record[@"lines"];
    } else if ([sign->_kind isEqual:@"speed"]) {
        float limit;if(!WayfindingNumber(record[@"limit"],&limit) || limit!=floorf(limit) || limit<10 || limit>130) return nil;
        sign->_limit=(NSInteger)limit;
    }
    return sign;
}
static void GuideArrow(LCMeshBatch *batch,RoadBoard board,float x,float y,float angle) {
    // Symbols on a highway board must remain legible even when the small
    // road glyph atlas has already reached its distant mip levels.
    simd_float2 points[]={{-.085f,-.27f},{.085f,-.27f},{.085f,.025f},{-.085f,.025f},
                         {-.27f,.025f},{.27f,.025f},{0,.32f}};
    float c=cosf(angle),s=sinf(angle);
    for(int i=0;i<7;i++){simd_float2 p=points[i];points[i]=(simd_float2){x+p.x*c-p.y*s,y+p.x*s+p.y*c};}
    BoardPlate(batch,board,39,points,4,.138f);BoardPlate(batch,board,39,points+4,3,.138f);
}
static void GuidePanel(LCMeshBatch *batch,RoadBoard board,float width,float height,NSArray<NSString*>*lines,NSString *arrow) {
    // The real plate sits against a metal beam or on its side bracket.
    // Slot 50 is the existing green street-sign finish, 57 the same glyph atlas.
    BoardSides(batch,board,11,width/2,.095f,-height/2,height/2);
    RoadBoard back={board.base,-board.right,-board.normal};
    BoardRect(batch,back,11,0,0,width,height,.095f);
    BoardRect(batch,board,39,0,0,width,height,.10f);
    BoardRect(batch,board,50,0,0,width-.075f,height-.075f,.112f);
    float lineY=lines.count==2 ? .65f:.36f;
    float step=lines.count==2?.72f:.90f;
    for(NSUInteger i=0;i<lines.count;++i)BoardPrint(batch,board,lines[i],lineY-i*step,width-.21f,step,1);
    BOOL up=[arrow containsString:@"↑"],right=[arrow containsString:@"→"],left=[arrow containsString:@"←"];
    if(up)GuideArrow(batch,board,right ? -.44f:0,-.75f,0);
    if(right)GuideArrow(batch,board,up ? .44f:0,-.75f,-M_PI_2);
    if(left)GuideArrow(batch,board,0,-.75f,M_PI_2);
}
- (void)draw:(LCMeshBatch *)batch {
    simd_float3 u={_travel.x,0,_travel.y},v={-_travel.y,0,_travel.x},up={0,1,0};
    if ([_kind isEqual:@"gantry"]) {
        simd_float3 ends[2];
        for(int i=0;i<2;++i){
            simd_float3 here=_center+v*_offset*(i?1:-1);here.y=[_bases[i] floatValue];
            ends[i]=_center+v*_offset*(i?1:-1)+up*GuideBeam;
            LCCityMember(batch,here,ends[i]+up*(GuideTop-GuideBeam+.12f),.18f,11,YES);
        }
        simd_float3 rise=up*(GuideTop-GuideBeam),span=ends[1]-ends[0];
        LCCityMember(batch,ends[0],ends[1],.12f,11,YES);
        LCCityMember(batch,ends[0]+rise,ends[1]+rise,.10f,11,YES);
        int panels=MAX(4,(int)ceilf(2*_offset/2.6f));
        for(int i=0;i<panels;i++){
            simd_float3 a=ends[0]+span*((float)i/panels),b=ends[0]+span*((float)(i+1)/panels);
            LCCityMember(batch,a+(i&1?rise:0),b+(i&1?0:rise),.058f,11,YES);
        }
        for (NSDictionary *panel in _panels) {
            float x=[panel[@"offset"] floatValue],width=[panel[@"width"] floatValue];
            RoadBoard board={_center+v*x+up*GuideCenter-u*.22f,v,-u};
            GuidePanel(batch,board,width,GuidePanelHeight,panel[@"lines"],WayfindingArrow(panel[@"arrow"]));
            // Back brackets connect each sign directly to the real crossbeam.
            for(int side=-1;side<=1;side+=2){
                simd_float3 top=_center+v*(x+side*width*.32f)+up*GuideBeam;
                LCCityMember(batch,top,top-u*.22f-up*.48f,.045f,11,YES);
            }
        }
        return;
    }
    BOOL guide=[_kind isEqual:@"guide"],speed=[_kind isEqual:@"speed"];
    float width=guide?3.2f:speed?1.10f:1.04f;
    float y=fmaxf(_center.y+2.9f,_bases[0].floatValue+2.42f);
    simd_float3 base=_center+v*_offset;base.y=_bases[0].floatValue;
    simd_float3 anchor=base;anchor.y=y+.5f;
    LCCityMember(batch,base,anchor,.06f,11,YES);
    RoadBoard board={anchor+v*(width/2-.18f)-up*.50f-u*.12f,v,-u};
    for(int i=-1;i<=1;i+=2){
        simd_float3 bracket=anchor+up*(-.50f+i*.32f);
        LCCityMember(batch,bracket,board.base+u*.10f+up*(i*.32f),.035f,11,YES);
    }
    if(guide)GuidePanel(batch,board,width,GuidePanelHeight,_lines,_arrow);
    else if(speed){
        BoardSides(batch,board,11,width/2,.065f,-.68f,.68f);
        RoadBoard back={board.base,-board.right,-board.normal};
        BoardRect(batch,back,11,0,0,width,1.36f,.065f);
        BoardRect(batch,board,41,0,0,width,1.36f,.080f);
        BoardRect(batch,board,39,0,0,width-.05f,1.31f,.099f);
        BoardPrint(batch,board,@"SPEED",.43f,.98f,.23f,.04f);
        BoardPrint(batch,board,@"LIMIT",.21f,.98f,.23f,.04f);
        BoardPrint(batch,board,[@(_limit) stringValue],-.13f,.95f,.56f,.04f);
        BoardPrint(batch,board,@"KM/H",-.49f,.85f,.20f,.04f);
    } else {
        RoadBoard back={board.base,-board.right,-board.normal};
        BoardDisc(batch,back,11,0,0,width*.59f,.065f,3,-M_PI_2);
        BoardDisc(batch,board,38,0,0,width*.59f,.085f,3,-M_PI_2);
        BoardDisc(batch,board,39,0,0,width*.41f,.10f,3,-M_PI_2);
        BoardPrint(batch,board,@"YIELD",.02f,.63f,.25f,.05f);
    }
}
- (void)solids:(void (^)(LCTransportSolid))emit {
    simd_float2 center=LCXZ(_center), u=_travel,v={-u.y,u.x};
    if ([_kind isEqual:@"gantry"]) {
        for(int i=0;i<2;i++)emit((LCTransportSolid){center+v*_offset*(i?1:-1),u,v,.18f,.18f,_bases[i].floatValue,_center.y+GuideTop+.12f});
        emit((LCTransportSolid){center,u,v,.12f,_offset+.12f,_center.y+GuideBeam-.12f,_center.y+GuideTop+.10f});
        for(NSDictionary *panel in _panels)emit((LCTransportSolid){center+v*[panel[@"offset"] floatValue]-u*.22f,u,v,.10f,[panel[@"width"] floatValue]/2,_center.y+GuideCenter-GuidePanelHeight/2,_center.y+GuideCenter+GuidePanelHeight/2});
    }else{
        BOOL guide=[_kind isEqual:@"guide"],speed=[_kind isEqual:@"speed"];
        float width=guide?3.2f:speed?1.1f:1.04f,h=guide?GuidePanelHeight:speed?1.36f:1.0f;
        float y=fmaxf(_center.y+2.9f,_bases[0].floatValue+2.42f);
        emit((LCTransportSolid){center+v*_offset,u,v,.06f,.06f,_bases[0].floatValue,y+.5f});
        emit((LCTransportSolid){center+v*(_offset+width/2-.18f)-u*.12f,u,v,.10f,width/2,y-h/2,y+h/2});
    }
}
@end

NSData *LCWayfindingPaintRead(id record) {
    if (![record isKindOfClass:NSDictionary.class]) return nil;
    id vertices=record[@"vertices"];
    if (![vertices isKindOfClass:NSArray.class] || ![vertices count] || [vertices count]%3 || [vertices count]>1536) return nil;
    NSMutableData *faces=[NSMutableData data];
    for (NSUInteger i=0;i<[vertices count];i+=3) {
        LCCityTriangle f;
        if (!WayfindingPoint(vertices[i],&f.a) || !WayfindingPoint(vertices[i+1],&f.b) || !WayfindingPoint(vertices[i+2],&f.c) ||
            simd_cross(f.b-f.a,f.c-f.a).y<=1.e-7f || simd_distance(f.a,f.b)>10 || simd_distance(f.a,f.c)>10) return nil;
        [faces appendBytes:&f length:sizeof(f)];
    }
    return faces;
}
void LCWayfindingPaintDraw(LCMeshBatch *batch,NSData *faces) {
    const LCCityTriangle *t=faces.bytes;
    for(NSUInteger i=0;i<faces.length/sizeof(*t);++i){
        LCCityTriangle f=t[i];simd_float3 n=simd_normalize(simd_cross(f.b-f.a,f.c-f.a));
        for(int j=0;j<3;j++){simd_float3 p=(simd_float3[]){f.a,f.b,f.c}[j];[batch vertex:p normal:n uv:LCXZ(p) light:1];}
        [batch triangle:9];
    }
}
