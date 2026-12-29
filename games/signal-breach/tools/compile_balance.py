#!/usr/bin/env python3
"""Compile canonical balance to immutable, addressable C data. No runtime JSON parser."""
import argparse, json, re, sys
from pathlib import Path
BASE=Path(__file__).resolve().parents[1]
def check(cond,msg):
    if not cond: raise ValueError(msg)
def keys(obj,*fields):
    check(type(obj) is dict and set(obj)==set(fields), 'expected exact keys: '+', '.join(fields))
def integer(n,lo,hi,label):
    check(type(n) is int and lo<=n<=hi,f'{label} must be an integer in {lo}..{hi}');return n
def unique(pairs):
    out={}
    for k,v in pairs:
        check(k not in out,'duplicate key '+k);out[k]=v
    return out
def render(src):
    d=json.loads(src,object_pairs_hook=unique)
    keys(d,'schemaVersion','player','playerWeapons','attacks','enemies','difficulty')
    integer(d['schemaVersion'],1,1,'schemaVersion')
    keys(d['difficulty'],'standard');keys(d['difficulty']['standard'])
    p=d['player'];keys(p,'hp','ap')
    hp=integer(p['hp'],1,127,'player HP');ap=integer(p['ap'],1,16,'player AP')
    keys(d['playerWeapons'],'pulseRifle');w=d['playerWeapons']['pulseRifle']
    keys(w,'apCost','damage','damageAgainstCover','burstRounds','aimMs','roundIntervalMs','tracerMetersPerSecond')
    for k,lo,hi in [('apCost',1,ap),('damage',1,127),('damageAgainstCover',1,w['damage']),('burstRounds',2,9),('aimMs',1,5000),('roundIntervalMs',1,2000),('tracerMetersPerSecond',1,255)]:integer(w[k],lo,hi,k)
    a=d['attacks'];keys(a,'enemyAttackAP','projectiles','support','contact','prismCharge')
    cost=integer(a['enemyAttackAP'],1,16,'enemyAttackAP')
    proj=a['projectiles'];keys(proj,'enemyDamageAgainstCover','guaranteedManhattan','linearFalloffCells','lossPerCellPct','minimumHitPct')
    cover=integer(proj['enemyDamageAgainstCover'],1,127,'enemy cover cap')
    near=integer(proj['guaranteedManhattan'],0,127,'guaranteed range');linear=integer(proj['linearFalloffCells'],1,50,'linear falloff')
    loss=integer(proj['lossPerCellPct'],1,99//linear,'falloff loss');floor=integer(proj['minimumHitPct'],1,100-linear*loss,'minimum accuracy')
    sup=a['support'];keys(sup,'lanternAllyRange','lanternAccuracyBonusPct','clampNextTurnAPLoss')
    sight=integer(sup['lanternAllyRange'],1,127,'support range');bonus=integer(sup['lanternAccuracyBonusPct'],0,100,'spotting bonus')
    pin=integer(sup['clampNextTurnAPLoss'],0,ap-1,'pin AP loss')
    keys(a['contact'],'impactMs','durationMs');ic=integer(a['contact']['impactMs'],1,5000,'impactMs');dur=integer(a['contact']['durationMs'],ic+1,10000,'durationMs')
    keys(a['prismCharge'],'telegraphTurns');integer(a['prismCharge']['telegraphTurns'],1,1,'implemented single-turn telegraph')
    roles=d['enemies'];check(type(roles) is dict and 1<=len(roles)<=31,'enemy count')
    ids=set();rows=[];rigs=set();types={'projectile':'BreachProjectile','contact':'BreachContact','charged':'BreachCharged'}
    for key,r in roles.items():
        check(re.fullmatch('[a-z][a-z0-9]{0,20}',key),'enemy key')
        keys(r,'id','hp','ap','move','side','attack','range','damage','rig')
        i=integer(r['id'],0,30,key+' id');check(i not in ids,'duplicate enemy ID');ids.add(i)
        integer(r['hp'],1,127,key+' HP');integer(r['ap'],cost,16,key+' AP')
        integer(r['move'],0,r['ap'],key+' move');integer(r['side'],1,3,key+' side')
        integer(r['damage'],1,127,key+' damage');integer(r['range'],1,255,key+' range')
        check(r['attack'] in types,key+' attack family');check(r['attack']!='contact' or r['range']==1,'contact reach must be 1')
        check(r['attack']!='charged' or r['move']==0,'charged artillery cannot relocate')
        rig=r['rig'];check(type(rig) is str and re.fullmatch('[A-Z][A-Za-z0-9]{0,23}',rig) and rig not in rigs,'unique native rig');rigs.add(rig)
        rows.append((i,f'X({key.capitalize()}, "{key}", "{rig}", {r["hp"]}, {r["move"]}, {r["range"]}, {r["damage"]}, {r["side"]}, {types[r["attack"]]}, {r["ap"]})'))
    check(ids==set(range(len(ids))),'role IDs must be dense and stable')
    lab='// Generated from config/balance.json by tools/compile_balance.py. Do not edit.\n'
    def guard(file,body):return lab+'#ifndef '+file+'\n#define '+file+'\n'+body+'#endif\n'
    def number(n):return f'{n/1000:.3f}f'
    props={'BreachTacticsMaxAP':ap,'BreachTacticsMaxHP':max(hp,max(r['hp'] for r in roles.values())),'BreachMarineHP':hp,'BreachTacticsEnemyAP':max(r['ap'] for r in roles.values()),'BreachTacticsAttackCost':w['apCost'],'BreachHostileAttackCost':cost,'BreachPulseDamage':w['damage'],'BreachPulseCoverDamage':w['damageAgainstCover'],'BreachBurstCount':w['burstRounds']}
    props.update(BreachEnemyCoverCap=cover,BreachGuaranteedManhattan=near,BreachLinearCells=linear,BreachLossPerCell=loss,
                 BreachMinimumHitPct=floor,BreachLanternSupportRange=sight,BreachLanternBonus=bonus,BreachClampNextTurnAPLoss=pin)
    h='enum { '+', '.join(f'{k}={v}' for k,v in props.items())+' };\n'
    h+=f'#define BreachBurstInterval {number(w["roundIntervalMs"])}\n#define BreachPulseAimSeconds {number(w["aimMs"])}\n#define BreachTracerSpeed {w["tracerMetersPerSecond"]}.0f\n'
    h+='#define BREACH_ENEMY_ROWS(X) '+chr(92)+'\n    '+(' '+chr(92)+'\n    ').join(v for _,v in sorted(rows))+'\n'
    return {'BreachBalance.h':guard('BREACH_BALANCE_H',h),'BreachContactTiming.h':guard('BREACH_CONTACT_TIMING_H',f'#define BreachContactImpactSeconds {number(ic)}\n#define BreachContactDurationSeconds {number(dur)}\n')}
def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--check',action='store_true');args=parser.parse_args()
    outputs=render((BASE/'config/balance.json').read_text())
    for name,value in outputs.items():
        path=BASE/'game'/name
        if args.check:check(path.exists() and path.read_text()==value,'stale '+name+'; run games/signal-breach/tools/compile_balance.py')
        else:path.write_text(value)
if __name__=='__main__':
    try:main()
    except (ValueError,TypeError) as err:sys.exit(str(err))
