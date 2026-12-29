#import "CityRender.h"

static NSString *const StripGeometry =
    @"#pragma varyings\n"
    @"float profile;\n"
    @"float laneWeight;\n"
    @"#pragma body\n"
    @"out.profile = _geometry.color.g;\n"
    @"out.laneWeight = _geometry.color.g > 0.0 ? _geometry.color.a : 0.0;\n"
    @"_geometry.color = float4(_geometry.color.rrr,1.0);\n";
static NSString *const WalkGeometry =
    @"#pragma varyings\n"
    @"float lawnDepth;\n"
    @"float vergeDepth;\n"
    @"float course;\n"
    @"#pragma body\n"
    @"out.lawnDepth = _geometry.color.g;\n"
    @"out.vergeDepth = _geometry.color.b;\n"
    @"out.course = _geometry.color.a;\n"
    @"_geometry.color = float4(_geometry.color.rrr,1.0);\n";
static NSString *const RoadArguments =
    @"#pragma arguments\n"
    @"texture2d<float> aggregate;\n"
    @"texture2d<float> fractures;\n"
    @"\n"
    @"texture2d<float> tar;\n";
static NSString *const RoadBody =
    @"\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"float2 washUV = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);\n"
    @"float wash = aggregate.sample(tiled,washUV/17.3).g;\n"
    @"float flecks = aggregate.sample(tiled,p.yx/5.73).g;\n"
    @"float pores = aggregate.sample(tiled,float2(washUV.y,-washUV.x)/1.37).g;\n"
    @"float wear = smoothstep(0.065,0.29,0.65*wash+0.35*flecks);\n"
    @"float silt = 1.0-smoothstep(0.105,0.149,0.52*wash+0.31*flecks+0.17*pores);\n"
    @"float pits = 1.0-smoothstep(0.073,0.112,0.7*pores+0.3*flecks);\n"
    @"float chalk = smoothstep(0.194,0.258,0.40*wash+0.60*flecks);\n"
    @"float3 weather = 1.0+0.06*chalk-float3(0.06,0.08,0.10)*silt-0.09*pits;\n"
    @"// Keep fractures in map space through junctions and painted triangles.\n"
    @"// Separate the two scans in scale and direction. Larger stains control\n"
    @"// where sections break up instead of repeating an entire broken tile.\n"
    @"constexpr sampler crackTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float fatigue = 0.35*(1.0-smoothstep(0.095,0.145,0.72*wash+0.28*flecks));\n"
    @"float3 broken = fractures.sample(crackTile,p/3.67).rgb;\n"
    @"float split = fractures.sample(crackTile,washUV.yx/float2(5.31,7.23)).g;\n"
    @"float breakage = fatigue*smoothstep(0.015,0.37,broken.r);\n"
    @"float crack = max(breakage,0.35*smoothstep(0.1,0.65,split)*smoothstep(0.13,0.22,flecks));\n"
    @"float chip = fatigue*broken.b*(1.0-crack);\n"
    @"\n"
    @"constexpr sampler stripTile(filter::linear,mip_filter::linear,s_address::repeat,t_address::clamp_to_edge,max_anisotropy(8));\n"
    @"\n"
    @"float2 street = _surface.diffuseTexcoord;\n"
    @"float2 lanes = float2(street.y,in.profile);\n"
    @"float edge = 0.5*lanes.y-abs(lanes.x);\n"
    @"float grit = step(0.5,lanes.y)*smoothstep(-0.15,0.02,edge)*(1.0-smoothstep(0.02,0.24+0.12*wear,edge));\n"
    @"float across = abs(fract((lanes.x+0.5*lanes.y)*0.5)*2.0-1.0);\n"
    @"float laneCenter = abs(across-0.5);\n"
    @"float traffic = (1.0-smoothstep(0.18,0.42,laneCenter))*smoothstep(0.02,0.2,edge);\n"
    @"traffic = mix(0.55,traffic,in.laneWeight);\n"
    @"grit *= in.laneWeight;\n"
    @"constexpr sampler roadTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float3 bed = tar.sample(roadTile,p*0.5).rgb;\n"
    @"float2 ribbon = float2(street.x*0.5,across);\n"
    @"float3 paving = tar.sample(stripTile,ribbon).rgb;\n"
    @"float3 rock = mix(bed,paving,0.72*in.laneWeight*step(0.5,lanes.y));\n"
    @"_surface.diffuse.rgb = rock*(0.91+0.12*wear);\n"
    @"\n"
    @"float grain = smoothstep(0.08,0.32,flecks);\n"
    @"float grade = (0.89+0.24*wear+0.12*grain)*(1.0-traffic*0.18);\n"
    @"float3 tint = mix(float3(4.59,4.03,3.83),float3(3.10,2.44,2.07),grit*(0.96-0.32*grain));\n"
    @"_surface.diffuse.rgb = mix(_surface.diffuse.rgb,float3(0.056),0.15)*grade*tint;\n";
static NSString *const RoadWheels =
    @"// A cleaner pair of wheel tracks borders a less travelled centre.\n"
    @"float wheels = (1.0-smoothstep(0.035,0.145,abs(laneCenter-0.23)))*in.laneWeight*step(0.5,lanes.y);\n"
    @"float deposit = saturate(grit*(0.08+0.16*silt+0.12*pits)+0.08*fatigue);\n"
    @"_surface.diffuse.rgb *= (1.0-0.20*wheels)*(1.0-float3(0.37,0.49,0.60)*deposit);\n";
// Optional comparison finishes are composed into the material at cook time.
// Both reuse the road's map-space masks and profile UVs, so markings, joins,
// and the single existing road draw keep their original geometry and coverage.
static NSString *const RoadSummerDetail =
    @"float verge = saturate(grit+0.25*(1.0-traffic)*silt);\n"
    @"float film = saturate(0.35+0.85*wear+0.6*pits-0.42*grain);\n"
    @"float wet = smoothstep(0.24,0.82,film*(0.5*traffic+0.5*wheels+0.42*verge));\n"
    @"float3 dust = float3(0.34,0.26,0.18)*(0.55+0.5*grain);\n"
    @"_surface.diffuse.rgb = mix(_surface.diffuse.rgb,dust,verge*0.23);\n"
    @"_surface.diffuse.rgb *= 1.0-float3(0.42,0.34,0.25)*wet;\n";
static NSString *const RoadWinterDetail =
    @"// Use the three registered scales already sampled by the asphalt.\n"
    @"// Snow breaks up along the ruts, with damp aggregate at their lips.\n"
    @"float winterFine = (pores-0.14)*(1.0-smoothstep(0.02,0.18,fwidth(street.x)));\n"
    @"float grains = clamp(2.7*(wash-0.14)+2.5*(flecks-0.14)+2.1*winterFine,-0.45,0.5);\n"
    @"float shoulderSnow = (1.0-smoothstep(0.02,0.42,edge))*in.laneWeight;\n"
    @"float packedSnow = saturate(0.52+3.8*(wash-0.14)+2.4*(flecks-0.14));\n"
    @"float compacted = saturate(0.25+0.22*traffic+0.52*wheels-0.55*shoulderSnow);\n"
    @"float exposed = smoothstep(0.38,0.88,compacted+0.85*grains+0.34*breakage);\n"
    @"float drift = smoothstep(0.38,0.84,0.9-compacted-0.85*grains+0.42*shoulderSnow);\n"
    @"float3 ice = float3(0.38,0.42,0.47)*(0.94-0.26*grains);\n"
    @"float3 powder = float3(0.78,0.84,0.90)*(0.96-0.18*grains);\n"
    @"float3 track = _surface.diffuse.rgb*float3(0.70,0.76,0.84);\n"
    @"float3 slush = mix(ice,float3(0.23,0.21,0.19),0.56+0.32*silt);\n"
    @"float3 crust = mix(mix(ice,slush,4.0*exposed*(1.0-exposed)),powder,drift);\n"
    @"_surface.diffuse.rgb = mix(crust,track,max(exposed,0.72*packedSnow*(1.0-shoulderSnow)));\n";
static NSString *const RoadFinish =
    @"\n"
    @"_surface.diffuse.rgb *= mix(float3(1.0),weather,0.63+0.37*grit)*(1.0-0.80*crack-0.29*chip);\n";
static NSString *const BikeFinish =
    @"_surface.diffuse.rgb *= mix(float3(0.31,0.72,0.46),float3(0.62,0.76,0.64),silt);\n";
static NSString *const PaintFinish =
    @"// The paint photo has transparent margins. Mirror its interior so a\n"
    @"// divider centred on the lane boundary stays a single solid stroke.\n"
    @"float along = abs(fract(0.5*ribbon.x)*2.0-1.0);\n"
    @"float4 chips = marking.sample(stripTile,0.08+0.84*float2(along,across)).rgba;\n"
    @"// Worn paint exposes the exact bed underneath, even where an\n"
    @"// old crosswalk crosses wheel paths or a split in the asphalt.\n"
    @"float scuff = saturate(0.52*silt+0.80*pits+0.36*traffic+0.28*fatigue+0.19*wheels);\n"
    @"float flake = smoothstep(0.42,0.78,scuff+1.6*(0.15-pores));\n"
    @"float coverage = chips.a*(0.78+0.19*wear)*(1.0-0.24*flake)*(1.0-0.95*crack);\n"
    @"float3 ivory = chips.rgb/max(0.1,chips.a) * markingTint;\n"
    @"_surface.diffuse.rgb = mix(_surface.diffuse.rgb,ivory,coverage);\n";
static NSString *const LotFinish =
    @"float3 coarse = aggregate.sample(tiled,washUV/4.0).rgb;\n"
    @"float neutral = dot(coarse,float3(0.2126,0.7152,0.0722))*0.40+0.155;\n"
    @"_surface.diffuse.rgb = mix(_surface.diffuse.rgb,float3(neutral)*grade,lotBlend);\n";
static NSString *const AsphaltWalkShader =
    @"#pragma arguments\n"
    @"texture2d<float> aggregate;\n"
    @"texture2d<float> fractures;\n"
    @"\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"float2 washUV = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);\n"
    @"float wash = aggregate.sample(tiled,washUV/17.3).g;\n"
    @"float flecks = aggregate.sample(tiled,p.yx/5.73).g;\n"
    @"float pores = aggregate.sample(tiled,float2(washUV.y,-washUV.x)/1.37).g;\n"
    @"float wear = smoothstep(0.065,0.29,0.65*wash+0.35*flecks);\n"
    @"float silt = 1.0-smoothstep(0.105,0.149,0.52*wash+0.31*flecks+0.17*pores);\n"
    @"float pits = 1.0-smoothstep(0.073,0.112,0.7*pores+0.3*flecks);\n"
    @"float chalk = smoothstep(0.194,0.258,0.40*wash+0.60*flecks);\n"
    @"float3 weather = 1.0+0.06*chalk-float3(0.06,0.08,0.10)*silt-0.09*pits;\n"
    @"// Keep fractures in map space through junctions and painted triangles.\n"
    @"// Separate the two scans in scale and direction. Larger stains control\n"
    @"// where sections break up instead of repeating an entire broken tile.\n"
    @"constexpr sampler crackTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float fatigue = 0.35*(1.0-smoothstep(0.095,0.145,0.72*wash+0.28*flecks));\n"
    @"float3 broken = fractures.sample(crackTile,p/3.67).rgb;\n"
    @"float split = fractures.sample(crackTile,washUV.yx/float2(5.31,7.23)).g;\n"
    @"float breakage = fatigue*smoothstep(0.015,0.37,broken.r);\n"
    @"float crack = max(breakage,0.35*smoothstep(0.1,0.65,split)*smoothstep(0.13,0.22,flecks));\n"
    @"float chip = fatigue*broken.b*(1.0-crack);\n"
    @"\n"
    @"_surface.diffuse.rgb *= weather*(1.0-0.70*crack-0.24*chip);\n";
static NSString *const PaverWalkShader =
    @"#pragma arguments\n"
    @"texture2d<float> aggregate;\n"
    @"texture2d<float> fractures;\n"
    @"\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"float2 washUV = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);\n"
    @"float wash = aggregate.sample(tiled,washUV/17.3).g;\n"
    @"float flecks = aggregate.sample(tiled,p.yx/5.73).g;\n"
    @"float pores = aggregate.sample(tiled,float2(washUV.y,-washUV.x)/1.37).g;\n"
    @"float wear = smoothstep(0.065,0.29,0.65*wash+0.35*flecks);\n"
    @"float silt = 1.0-smoothstep(0.105,0.149,0.52*wash+0.31*flecks+0.17*pores);\n"
    @"float pits = 1.0-smoothstep(0.073,0.112,0.7*pores+0.3*flecks);\n"
    @"float chalk = smoothstep(0.194,0.258,0.40*wash+0.60*flecks);\n"
    @"float3 weather = 1.0+0.06*chalk-float3(0.06,0.08,0.10)*silt-0.09*pits;\n"
    @"// Keep fractures in map space through junctions and painted triangles.\n"
    @"// Separate the two scans in scale and direction. Larger stains control\n"
    @"// where sections break up instead of repeating an entire broken tile.\n"
    @"constexpr sampler crackTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float fatigue = 0.35*(1.0-smoothstep(0.095,0.145,0.72*wash+0.28*flecks));\n"
    @"float3 broken = fractures.sample(crackTile,washUV/2.81).rgb;\n"
    @"float crack = fatigue*smoothstep(0.015,0.37,broken.r);\n"
    @"float chip = fatigue*broken.b*(1.0-crack);\n"
    @"\n"
    @"_surface.diffuse.rgb *= weather*(1.0-0.70*crack-0.24*chip);\n";
static NSString *const CurbShader =
    @"#pragma arguments\n"
    @"texture2d<float> aggregate;\n"
    @"texture2d<float> fractures;\n"
    @"\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"float2 washUV = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);\n"
    @"float wash = aggregate.sample(tiled,washUV/17.3).g;\n"
    @"float flecks = aggregate.sample(tiled,p.yx/5.73).g;\n"
    @"float pores = aggregate.sample(tiled,float2(washUV.y,-washUV.x)/1.37).g;\n"
    @"float wear = smoothstep(0.065,0.29,0.65*wash+0.35*flecks);\n"
    @"float silt = 1.0-smoothstep(0.105,0.149,0.52*wash+0.31*flecks+0.17*pores);\n"
    @"float pits = 1.0-smoothstep(0.073,0.112,0.7*pores+0.3*flecks);\n"
    @"float chalk = smoothstep(0.194,0.258,0.40*wash+0.60*flecks);\n"
    @"float3 weather = 1.0+0.06*chalk-float3(0.06,0.08,0.10)*silt-0.09*pits;\n"
    @"// Keep fractures in map space through junctions and painted triangles.\n"
    @"// Separate the two scans in scale and direction. Larger stains control\n"
    @"// where sections break up instead of repeating an entire broken tile.\n"
    @"constexpr sampler crackTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float fatigue = 0.35*(1.0-smoothstep(0.095,0.145,0.72*wash+0.28*flecks));\n"
    @"float3 broken = fractures.sample(crackTile,washUV/2.81).rgb;\n"
    @"float crack = fatigue*smoothstep(0.015,0.37,broken.r);\n"
    @"float chip = fatigue*broken.b*(1.0-crack);\n"
    @"\n"
    @"float2 uv = _surface.diffuseTexcoord;\n"
    @"float joint = abs(fract(uv.x/1.6+0.5)-0.5)*1.6;\n"
    @"float pixel = max(0.002,fwidth(uv.x));\n"
    @"float cut = (1.0-smoothstep(0.005,0.013+pixel,joint))*min(1.0,0.024/pixel);\n"
    @"\n"
    @"float lip = 1.0-smoothstep(0.006,0.025,abs(uv.y-0.148));\n"
    @"float shade = smoothstep(0.0,0.09,uv.y)*(1.0-smoothstep(0.267,0.308,uv.y));\n"
    @"float wick = 1.0-smoothstep(0.0,0.045+0.12*silt,uv.y);\n"
    @"float dirt = max(wick,1.0-shade)*saturate(0.30+0.6*silt+0.4*pits);\n"
    @"_surface.diffuse.rgb *= weather*(1.0-0.64*cut);\n"
    @"_surface.ambient.rgb *= saturate((0.50+0.95*shade+0.32*lip)/1.45);\n"
    @"_surface.diffuse.rgb *= (1.0-0.18*dirt)*(1.0-0.48*crack-0.22*chip);\n";
static NSString *const RepairGeometry =
    @"#pragma varyings\n"
    @"float2 repairSize;\n"
    @"#pragma body\n"
    @"out.repairSize = _geometry.color.gb;\n"
    @"_geometry.color = float4(_geometry.color.rrr,1.0);\n";
static NSString *const RepairShader =
    @"#pragma arguments\n"
    @"texture2d<float> stone;\n"
    @"#pragma transparent\n"
    @"#pragma body\n"
    @"constexpr sampler tile(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"float grain = stone.sample(tile,p.yx/2.0).g;\n"
    @"float blotch = stone.sample(tile,p/8.31).g;\n"
    @"float aged = 1.0-smoothstep(0.11,0.21,blotch);\n"
    @"// Long utility cuts have sawn corners. Squarer fills can follow\n"
    @"// a ragged pothole. Distances are in metres, including the seal.\n"
    @"float2 size = in.repairSize;\n"
    @"float shortSide = min(size.x,size.y);\n"
    @"float roundness = smoothstep(0.34,0.90,shortSide/max(size.x,size.y));\n"
    @"float radius = 0.025+0.36*shortSide*roundness;\n"
    @"float2 q = (abs(_surface.diffuseTexcoord-0.5)-0.5)*size+radius+0.085;\n"
    @"float edge = length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;\n"
    @"edge += clamp((0.13+0.30*roundness)*(grain-0.16)+0.20*(blotch-0.16),-0.045,0.095);\n"
    @"float seal = (1.0-smoothstep(0.009,0.036,abs(edge)))*(1.0-0.55*roundness);\n"
    @"float fill = (0.034+0.16*grain+0.036*aged)*(1.0-0.64*seal);\n"
    @"_surface.diffuse.a = (1.0-smoothstep(0.01,0.039,edge))*\n"
    @"                     saturate(0.86-0.27*aged+0.32*_surface.diffuse.a+0.38*seal);\n"
    @"_surface.diffuse.rgb = float3(0.90,0.95,1.0)*fill*_surface.diffuse.a;\n";
static NSString *const SidewalkShader =
    @"#pragma arguments\n"
    @"texture2d<float> pavers;\n"
    @"texture2d<float> aggregate;\n"
    @"texture2d<float> fractures;\n"
    @"\n"
    @"texture2d<float> grassMap;\n"
    @"texture2d<float> landCover;\n"
    @"float4 landCoverBounds;\n"
    @"\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"constexpr sampler atlas(filter::linear,mip_filter::linear,address::clamp_to_edge);\n"
    @"float2 rotated = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);\n"
    @"float3 broad = grassMap.sample(tiled,rotated/23.0).rgb;\n"
    @"constexpr sampler lawnTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float3 blade = grassMap.sample(lawnTile,p/4.0).rgb;\n"
    @"float3 grass = mix(blade,broad,0.22)*float3(0.52,0.83,0.47);\n"
    @"float3 cover = landCover.sample(atlas,(p-landCoverBounds.xy)/landCoverBounds.zw).rgb;\n"
    @"float3 shade = mix(float3(1.0),float3(0.47,0.60,0.42),cover.b);\n"
    @"\n"
    @"float2 washUV = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);\n"
    @"float wash = aggregate.sample(tiled,washUV/17.3).g;\n"
    @"float flecks = aggregate.sample(tiled,p.yx/5.73).g;\n"
    @"float pores = aggregate.sample(tiled,float2(washUV.y,-washUV.x)/1.37).g;\n"
    @"float wear = smoothstep(0.065,0.29,0.65*wash+0.35*flecks);\n"
    @"float silt = 1.0-smoothstep(0.105,0.149,0.52*wash+0.31*flecks+0.17*pores);\n"
    @"float pits = 1.0-smoothstep(0.073,0.112,0.7*pores+0.3*flecks);\n"
    @"float chalk = smoothstep(0.194,0.258,0.40*wash+0.60*flecks);\n"
    @"float3 weather = 1.0+0.06*chalk-float3(0.06,0.08,0.10)*silt-0.09*pits;\n"
    @"// Keep fractures in map space through junctions and painted triangles.\n"
    @"// Separate the two scans in scale and direction. Larger stains control\n"
    @"// where sections break up instead of repeating an entire broken tile.\n"
    @"constexpr sampler crackTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float fatigue = 0.35*(1.0-smoothstep(0.095,0.145,0.72*wash+0.28*flecks));\n"
    @"float3 broken = fractures.sample(crackTile,washUV/2.81).rgb;\n"
    @"float crack = fatigue*smoothstep(0.015,0.37,broken.r);\n"
    @"float chip = fatigue*broken.b*(1.0-crack);\n"
    @"\n"
    @"constexpr sampler stripTile(filter::linear,mip_filter::linear,s_address::repeat,t_address::clamp_to_edge,max_anisotropy(8));\n"
    @"\n"
    @"float2 uv = _surface.diffuseTexcoord;\n"
    @"float inset = min(uv.y,in.vergeDepth);\n"
    @"// The photograph spans six 1.6 m curb sections and the full walk.\n"
    @"float3 grain = pavers.sample(stripTile,float2(in.course/9.6,uv.x)).rgb;\n"
    @"float curbside = 1.0-smoothstep(0.61,0.72,abs(inset));\n"
    @"float3 slab = grain*float3(1.72,1.42,1.23)+float3(0.11,0.094,0.086);\n"
    @"slab *= 0.80+0.38*wear+0.11*chalk;\n"
    @"float residue = 1.0-smoothstep(0.0,0.35+0.48*silt,min(abs(inset),in.lawnDepth));\n"
    @"float grime = saturate(0.35*curbside+residue*(0.16+0.23*silt+0.16*pits)+0.15*fatigue);\n"
    @"slab *= mix(float3(1.0),weather,0.72+0.28*residue)*(1.0-float3(0.46,0.55,0.65)*grime);\n"
    @"slab *= 1.0-0.68*crack-0.25*chip;\n"
    @"float lawn = 1.0-smoothstep(0.18,0.76,cover.r+cover.g);\n"
    @"float edge = in.lawnDepth+clamp(0.14*(blade.g-0.20)+0.06*(broad.g-0.20),-0.023,0.023);\n"
    @"float overlap = lawn*(1.0-smoothstep(0.015,0.075,edge));\n"
    @"float contact = lawn*(1.0-smoothstep(0.01,0.12,edge));\n"
    @"slab = mix(slab,grass,overlap);\n"
    @"float3 slabSky = mix(float3(1),shade,overlap)*(1.0-0.19*contact);\n"
    @"\n"
    @"// A taper reveals less of the same course. Keep the fine blades\n"
    @"// and the broad patches aligned to the curb through the blend.\n"
    @"float3 turf = grassMap.sample(stripTile,float2(in.course*0.25,0.20+uv.y*0.25)).rgb;\n"
    @"float3 patches = grassMap.sample(stripTile,float2(in.course/13.0,0.68+uv.y/13.0)).rgb;\n"
    @"float3 vergeGrass = mix(turf,patches,0.22)*float3(0.52,0.83,0.47);\n"
    @"float fringe = clamp(0.18*(turf.g-0.20)+0.08*(patches.g-0.20),-0.034,0.034);\n"
    @"float seam = in.vergeDepth+fringe;\n"
    @"float curbShade = 1.0-smoothstep(0.15,0.28,uv.y+fringe);\n"
    @"float seamShade = 1.0-smoothstep(0.01,0.12,abs(seam));\n"
    @"// Between opposing carriageways a signed inset can fall inside\n"
    @"// both road profiles. A clamped strip there repeats one row of\n"
    @"// texels across the island. Carry the lawn projection through it.\n"
    @"float median = smoothstep(0.0,0.5,-uv.y);\n"
    @"vergeGrass = mix(vergeGrass,grass,median);\n"
    @"float paving = smoothstep(-0.015,0.075,seam);\n"
    @"_surface.diffuse.rgb = mix(vergeGrass,slab,paving);\n"
    @"_surface.ambient.rgb *= mix(shade*(1.0-0.31*curbShade*(1.0-median)),slabSky,paving)*(1.0-0.19*seamShade);\n";
static NSString *const TrailShader =
    @"#pragma arguments\n"
    @"texture2d<float> landCover;\n"
    @"float4 landCoverBounds;\n"
    @"#pragma body\n"
    @"constexpr sampler atlas(filter::linear,mip_filter::linear,address::clamp_to_edge);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"float shadow = landCover.sample(atlas,(p-landCoverBounds.xy)/landCoverBounds.zw).b;\n"
    @"_surface.ambient.rgb *= mix(float3(1.0),float3(0.47,0.60,0.42),shadow);\n";
static NSString *const LandShader =
    @"#pragma arguments\n"
    @"texture2d<float> soil;\n"
    @"texture2d<float> hardscape;\n"
    @"texture2d<float> grassMap;\n"
    @"texture2d<float> landCover;\n"
    @"float4 landCoverBounds;\n"
    @"\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"constexpr sampler atlas(filter::linear,mip_filter::linear,address::clamp_to_edge);\n"
    @"float2 rotated = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);\n"
    @"float3 broad = grassMap.sample(tiled,rotated/23.0).rgb;\n"
    @"constexpr sampler lawnTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float3 blade = grassMap.sample(lawnTile,p/4.0).rgb;\n"
    @"float3 grass = mix(blade,broad,0.22)*float3(0.52,0.83,0.47);\n"
    @"float3 cover = landCover.sample(atlas,(p-landCoverBounds.xy)/landCoverBounds.zw).rgb;\n"
    @"float3 shade = mix(float3(1.0),float3(0.47,0.60,0.42),cover.b);\n"
    @"\n";
// Polygon edges define turf coverage. The filtered map only darkens the
// blades near paving, so a distant mip cannot turn the lawn into concrete.
static NSString *const LawnFinish =
    // The survey green channel is bare/compacted soil coverage only under
    // real play equipment, short worn foot links and intentional shrub beds.
    // Both sides use the existing licensed photographic terrain; filtering
    // lets grass blades mingle with earth instead of a hard asphalt edge.
    @"_surface.diffuse.rgb = grass;\n"
    @"if (cover.g>0.06) {\n"
    @"    float3 sand = soil.sample(tiled,p/8.0).rgb*float3(1.22,1.10,0.93);\n"
    @"    float3 stone = hardscape.sample(tiled,p/6.0).rgb;\n"
    @"    float3 earth = mix(sand,stone,0.32)*float3(0.76,0.68,0.59);\n"
    @"    float wear = smoothstep(0.06,0.94,cover.g)*(0.80+0.20*smoothstep(0.12,0.46,blade.g));\n"
    @"    _surface.diffuse.rgb = mix(grass,earth,wear);\n"
    @"}\n"
    @"_surface.ambient.rgb *= shade*(1.0-0.32*cover.r);\n";
static NSString *const EarthFinish =
    @"float3 sand = soil.sample(tiled,p/8.0).rgb*float3(1.22,1.10,0.93);\n"
    @"float3 stone = hardscape.sample(tiled,p/6.0).rgb;\n"
    @"float3 concrete = stone*0.68+float3(0.13,0.14,0.15);\n"
    @"float3 earth = mix(sand,stone,0.32)*float3(0.76,0.68,0.59);\n"
    @"// Paving and bare earth are disjoint fractions of a filtered texel.\n"
    @"// A boundary between them can have no grass at all.\n"
    @"float3 land = grass*saturate(1.0-cover.r-cover.g)+earth*cover.g+concrete*cover.r;\n"
    @"_surface.ambient.rgb *= shade;\n"
    @"_surface.diffuse.rgb = land;\n";
// Flat sea at the authored datum. Large swells and wind ripples vary
// independently in world metres; the sky glints change with the viewer.
static NSString *const WaterShader =
    @"#pragma body\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"float t = scn_frame.time;\n"
    @"float slopeX = 0.06*cos(dot(p,float2(.46,.19))+t*.72) + 0.035*cos(dot(p,float2(2.04,-.83))+t*1.41);\n"
    @"float slopeZ = 0.05*cos(dot(p,float2(.25,-.61))-t*.65) + 0.023*cos(dot(p,float2(1.09,2.44))-t*1.27);\n"
    @"float3 n = normalize((scn_frame.viewTransform * float4(-slopeX,1.0,-slopeZ,0.0)).xyz);\n"
    @"float fresnel = pow(1.0-saturate(dot(n,normalize(-_surface.position))),3.0);\n"
    @"_surface.normal = n;\n"
    @"_surface.diffuse.rgb = mix(float3(.035,.19,.19),float3(.22,.37,.45),fresnel);\n";

static NSString *const GroundConcreteShader =
    @"#pragma arguments\n"
    @"texture2d<float> stains;\n"
    @"texture2d<float> aggregate;\n"
    @"texture2d<float> fractures;\n"
    @"\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"float2 washUV = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);\n"
    @"float wash = aggregate.sample(tiled,washUV/17.3).g;\n"
    @"float flecks = aggregate.sample(tiled,p.yx/5.73).g;\n"
    @"float pores = aggregate.sample(tiled,float2(washUV.y,-washUV.x)/1.37).g;\n"
    @"float wear = smoothstep(0.065,0.29,0.65*wash+0.35*flecks);\n"
    @"float silt = 1.0-smoothstep(0.105,0.149,0.52*wash+0.31*flecks+0.17*pores);\n"
    @"float pits = 1.0-smoothstep(0.073,0.112,0.7*pores+0.3*flecks);\n"
    @"float chalk = smoothstep(0.194,0.258,0.40*wash+0.60*flecks);\n"
    @"float3 weather = 1.0+0.06*chalk-float3(0.06,0.08,0.10)*silt-0.09*pits;\n"
    @"// Keep fractures in map space through junctions and painted triangles.\n"
    @"// Separate the two scans in scale and direction. Larger stains control\n"
    @"// where sections break up instead of repeating an entire broken tile.\n"
    @"constexpr sampler crackTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float fatigue = 0.35*(1.0-smoothstep(0.095,0.145,0.72*wash+0.28*flecks));\n"
    @"float3 broken = fractures.sample(crackTile,washUV/2.81).rgb;\n"
    @"float crack = fatigue*smoothstep(0.015,0.37,broken.r);\n"
    @"float chip = fatigue*broken.b*(1.0-crack);\n"
    @"\n"
    @"float3 grain = _surface.diffuse.rgb;\n"
    @"float3 stain = stains.sample(tiled,p/8.5).rgb;\n"
    @"float2 cut = abs(fract(p/3.0+0.5)-0.5)*3.0;\n"
    @"float2 width = max(fwidth(p),float2(0.002));\n"
    @"float2 joint = (1.0-smoothstep(float2(0.0),width+0.012,cut))*saturate(0.025/width);\n"
    @"float3 cement = mix(grain,stain,0.10);\n"
    @"float seam = max(joint.x,joint.y);\n"
    @"_surface.diffuse.rgb = (cement*0.70+float3(0.14,0.15,0.16))*weather*(1.0-0.44*seam);\n"
    @"_surface.diffuse.rgb *= 1.0-0.68*crack-0.25*chip;\n";

static SCNMaterial *StreetPhoto(NSArray<NSURL *> *roots,NSString *name,NSString *file,NSUInteger tile,BOOL transparent) {
    SCNMaterial *material = [SCNMaterial material];
    material.name = [@"StreetBlock:" stringByAppendingString:name];
    material.lightingModelName = SCNLightingModelLambert;
    material.diffuse.contents = LCCityImage(roots,[@"street-block/" stringByAppendingString:file],tile);
    material.diffuse.minificationFilter = material.diffuse.magnificationFilter = material.diffuse.mipFilter = SCNFilterModeLinear;
    material.diffuse.maxAnisotropy = 8;
    if (tile) LCSurfaceTile(material,(simd_float2){1,1});
    if (transparent) {
        material.blendMode = SCNBlendModeAlpha;
        material.transparencyMode = SCNTransparencyModeAOne;
        material.writesToDepthBuffer = NO;
    }
    return material;
}

static SCNMaterialProperty *LinearSampler(id image) {
    SCNMaterialProperty *property = [SCNMaterialProperty materialPropertyWithContents:image];
    property.mipFilter = SCNFilterModeLinear;
    return property;
}

static void BindWeather(SCNMaterial *material,SCNMaterial *deck,SCNMaterialProperty *fractures) {
    [material setValue:deck.diffuse forKey:@"aggregate"];
    [material setValue:fractures forKey:@"fractures"];
}

// A different sampler set or shading operation is a different recipe; paint
// color and parking blend weight are material data, not program source.
typedef enum { RoadBare, RoadBike, RoadMarking, RoadParking, RoadRecipeCount } RoadRecipe;
typedef struct {
    __unsafe_unretained NSString *slot;
    RoadRecipe recipe;
    SCNVector3 tint;
    float blend;
} RoadStyle;

static const RoadStyle RoadStyles[] = {
    {.slot=@"lanes", .recipe=RoadBare},
    {.slot=@"bikeLane", .recipe=RoadBike},
    {.slot=@"paint", .recipe=RoadMarking, .tint={1,1,1}},
    {.slot=@"yellow", .recipe=RoadMarking, .tint={1,.62f,.035f}},
    {.slot=@"lot", .recipe=RoadParking, .blend=.72f},
    {.slot=@"asphaltLot", .recipe=RoadParking, .blend=.12f},
};

static NSDictionary *RoadModifiers(NSString *arguments,NSString *finish) {
    return @{SCNShaderModifierEntryPointGeometry:StripGeometry,SCNShaderModifierEntryPointSurface:
        [@[RoadArguments,arguments,RoadBody,RoadWheels,finish,RoadFinish] componentsJoinedByString:@""]};
}

static NSString *RoadComparisonVariant(void) {
    const char *value=getenv("FLIGHTSIM_ROAD_VARIANT");
    if (!value) return @"baseline";
    NSString *variant=[NSString stringWithUTF8String:value];
    return [@[@"baseline",@"summer",@"winter"] containsObject:variant] ? variant : @"baseline";
}

@implementation LCStreetFinishes {
    NSArray<NSURL *> *_roots;
    simd_float2 _low;
    id _landCover;
    __weak SCNMaterialProperty *_marking;
}
- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots low:(simd_float2)low landCover:(id)landCover {
    if ((self=[super init])) {
        _roots=roots.copy;
        _low=low;
        _landCover=landCover;
    }
    return self;
}

// The material owns the shared sampler and its image while in use.
- (SCNMaterialProperty *)marking {
    SCNMaterialProperty *marking=_marking;
    if (!marking) {
        marking=StreetPhoto(_roots,@"ivory-worn-marking",@"white.png",0,YES).diffuse;
        _marking=marking;
    }
    return marking;
}

- (SCNMaterial *)finish:(NSString *)name deck:(SCNMaterial *)deck cast:(SCNMaterial *)cast {
    NSArray *roots=_roots;
    simd_float2 low=_low;
    id landCover=_landCover;
    static NSDictionary *recipes[RoadRecipeCount];
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSString *variant=RoadComparisonVariant();
        NSString *detail=[variant isEqual:@"winter"] ? RoadWinterDetail :
            [variant isEqual:@"summer"] ? RoadSummerDetail : @"";
        recipes[RoadBare] = RoadModifiers(@"",detail);
        recipes[RoadBike] = RoadModifiers(@"",[detail stringByAppendingString:BikeFinish]);
        recipes[RoadMarking] = RoadModifiers(@"texture2d<float> marking;\nfloat3 markingTint;\n",
                                               [detail stringByAppendingString:PaintFinish]);
        recipes[RoadParking] = RoadModifiers(@"float lotBlend;\n",[LotFinish stringByAppendingString:detail]);
    });
    for (NSUInteger i=0;i<sizeof(RoadStyles)/sizeof(*RoadStyles);++i) {
        const RoadStyle *style = &RoadStyles[i];
        if (![name isEqual:style->slot]) continue;
        SCNMaterial *road = StreetPhoto(roots,@"asphalt",@"asphalt.jpg",256,NO);
        BindWeather(road,deck,LinearSampler(LCCityImage(roots,@"street-block/fractures.png",0)));
        [road setValue:LinearSampler(road.diffuse.contents) forKey:@"tar"];
        road.diffuse.contentsTransform = SCNMatrix4Identity;
        road.shaderModifiers = recipes[style->recipe];
        if (style->recipe==RoadMarking) {
            [road setValue:self.marking forKey:@"marking"];
            [road setValue:[NSValue valueWithSCNVector3:style->tint] forKey:@"markingTint"];
        } else if (style->recipe==RoadParking) {
            [road setValue:@(style->blend) forKey:@"lotBlend"];
        }
        return road;
    }
    NSArray *names = @[@"asphaltWalk",@"paverWalk",@"curb"];
    NSArray *files = @[@"asphalt.jpg",@"paving-stones.jpg",@"curb.jpg"];
    NSArray *shaders = @[AsphaltWalkShader,PaverWalkShader,CurbShader];
    for (NSUInteger i=0;i<names.count;++i) {
        if (![name isEqual:names[i]]) continue;
        SCNMaterial *walk = StreetPhoto(roots,[files[i] stringByDeletingPathExtension],files[i],i==2 ? 128 : 256,NO);
        if (i==2) walk.diffuse.wrapT = SCNWrapModeClamp;
        BindWeather(walk,deck,LinearSampler(LCCityImage(roots,@"street-block/fractures.png",0)));
        walk.shaderModifiers = @{SCNShaderModifierEntryPointSurface:shaders[i]};
        return walk;
    }
    if ([name isEqual:@"dust"]) {
        SCNMaterial *dust = StreetPhoto(roots,@"gutter-grit",@"dust.png",0,YES);
        dust.transparency = .25;
        return dust;
    }
    if ([name isEqual:@"repair"]) {
        SCNMaterial *repair = StreetPhoto(roots,@"asphalt-repair",@"repair.png",0,YES);
        [repair setValue:deck.diffuse forKey:@"stone"];
        repair.shaderModifiers = @{SCNShaderModifierEntryPointGeometry:RepairGeometry,SCNShaderModifierEntryPointSurface:RepairShader};
        return repair;
    }
    // A real stamped paint photograph, independent of lane-axis UVs.
    // The clipped yard marking supplies its own short metric rectangle.
    if ([name isEqual:@"yardMarking"]) {
        SCNMaterial *yardPaint=StreetPhoto(roots,@"yard-ivory-marking",@"white.png",0,YES);
        yardPaint.diffuse.wrapS=yardPaint.diffuse.wrapT=SCNWrapModeClamp;
        return yardPaint;
    }
    if ([@[@"manhole-a",@"manhole-b",@"storm-drain"] containsObject:name]) {
        NSString *kind=name;
        SCNMaterial *hardware=StreetPhoto(roots,kind,[kind stringByAppendingPathExtension:@"png"],0,NO);
        // Solid metal is an opaque cutout, not a translucent road film.
        // Retain real rim silhouettes, write depth on the fittings only,
        // and keep lower dust/repair stamps behind their actual surface.
        hardware.shaderModifiers=@{SCNShaderModifierEntryPointFragment:
            @"#pragma opaque\n#pragma body\n"
            @"if (_output.color.a < 0.435) { discard_fragment(); }\n"
            @"_output.color.a = 1.0;\n"};
        hardware.diffuse.wrapS=hardware.diffuse.wrapT=SCNWrapModeClamp;
        return hardware;
    }
    if ([name isEqual:@"groundConcrete"]) {
        SCNMaterial *slab = [deck copy];
        slab.name = @"CityMap:ground-concrete";
        BindWeather(slab,deck,LinearSampler(LCCityImage(roots,@"street-block/fractures.png",0)));
        [slab setValue:cast.diffuse forKey:@"stains"];
        slab.shaderModifiers = @{SCNShaderModifierEntryPointSurface:GroundConcreteShader};
        return slab;
    }

    // The survey spans [low, -low]. xy is its world origin and zw its extent.
    NSValue *bounds = [NSValue valueWithSCNVector4:SCNVector4Make(low.x,low.y,-2*low.x,-2*low.y)];
    SCNMaterialProperty *cover = LinearSampler(landCover);
    if ([name isEqual:@"sidewalk"]) {
        SCNMaterial *sidewalk = LCCityMaterial(0xffffff,NO);
        sidewalk.name = @"StreetBlock:sidewalk";
        BindWeather(sidewalk,deck,LinearSampler(LCCityImage(roots,@"street-block/fractures.png",0)));
        [sidewalk setValue:LinearSampler(LCCityImage(roots,@"street-block/pavement.jpg",0)) forKey:@"pavers"];
        [sidewalk setValue:cover forKey:@"landCover"];
        [sidewalk setValue:bounds forKey:@"landCoverBounds"];
        [sidewalk setValue:LinearSampler(LCCityImage(roots,@"coast/grass.jpg",0)) forKey:@"grassMap"];
        sidewalk.shaderModifiers = @{SCNShaderModifierEntryPointGeometry:WalkGeometry,SCNShaderModifierEntryPointSurface:
                                     SidewalkShader};
        return sidewalk;
    }
    if ([name isEqual:@"trail"]) {
        SCNMaterial *trail = LCCityMaterial(0xffffff,NO);
        trail.name = @"Coast:trail";
        trail.diffuse.contents = LCCityImage(roots,@"coast/trail.png",0);
        trail.diffuse.wrapS = SCNWrapModeClamp;
        trail.diffuse.wrapT = SCNWrapModeRepeat;
        trail.diffuse.mipFilter = SCNFilterModeLinear;
        trail.diffuse.maxAnisotropy = 8;
        [trail setValue:cover forKey:@"landCover"];
        [trail setValue:bounds forKey:@"landCoverBounds"];
        trail.shaderModifiers = @{SCNShaderModifierEntryPointSurface:TrailShader};
        return trail;
    }
    if ([name isEqual:@"earth"] || [name isEqual:@"lawn"]) {
        SCNMaterial *earth = LCCityMaterial(0xffffff,NO);
        earth.name = @"Coast:land-cover";
        [earth setValue:cover forKey:@"landCover"];
        [earth setValue:bounds forKey:@"landCoverBounds"];
        [earth setValue:LinearSampler(LCCityImage(roots,@"coast/grass.jpg",0)) forKey:@"grassMap"];
        [earth setValue:cast.diffuse forKey:@"hardscape"];
        [earth setValue:LinearSampler(LCCityImage(roots,@"coast/sand.jpg",0)) forKey:@"soil"];
        earth.shaderModifiers = @{SCNShaderModifierEntryPointSurface:[LandShader stringByAppendingString:EarthFinish]};
        if ([name isEqual:@"earth"]) return earth;
        SCNMaterial *lawn = [earth copy];
        lawn.name = @"StreetBlock:lawn";
        lawn.shaderModifiers = @{SCNShaderModifierEntryPointSurface:[LandShader stringByAppendingString:LawnFinish]};
        return lawn;
    }
    if ([name isEqual:@"sand"]) {
        SCNMaterial *sand = LCCityMaterial(0xffffff,NO);
        sand.name = @"Coast:beach-sand";
        sand.diffuse.contents = LCCityImage(roots,@"coast/sand.jpg",0);
        // Terrain UVs are in metres. Keep the photograph at consistent scale in all tiles.
        sand.diffuse.wrapS = sand.diffuse.wrapT = SCNWrapModeRepeat;
        sand.diffuse.contentsTransform = SCNMatrix4MakeScale(.16,.16,1);
        sand.diffuse.mipFilter = SCNFilterModeLinear;
        sand.diffuse.maxAnisotropy = 8;
        return sand;
    }
    if ([name isEqual:@"water"]) {
        SCNMaterial *water = LCCityMaterial(0xffffff,NO);
        water.name = @"Coast:shallow-sea";
        water.lightingModelName = SCNLightingModelBlinn;
        water.specular.contents = LCCityPaint(0xa6b7c1,1);
        water.shininess = .58;
        water.shaderModifiers = @{SCNShaderModifierEntryPointSurface:WaterShader};
        return water;
    }
    [NSException raise:NSInvalidArgumentException format:@"Unknown street finish %@",name];
    return nil;
}
@end
