#import <CommonCrypto/CommonDigest.h>
// Physical field delimiters distinguish missing groups/tiles even if byte
// concatenations happen to be equal. No GPU or game state is overridden.
static CC_SHA256_CTX HX;
static void HU(uint64_t v){CC_SHA256_Update(&HX,&v,sizeof(v));}
static void HB(NSData *d){HU(d.length);if(d.length)CC_SHA256_Update(&HX,d.bytes,(CC_LONG)d.length);}
static void HM(LCMesh *mesh) {
    HU(mesh!=nil);if(!mesh)return;HB(mesh.vertices);HB(mesh.colors);HU(mesh.groups.count);
    for(LCMeshGroup *g in mesh.groups){HU(g.slot);HB(g.indices);}
}
static void HT(NSArray *rows){
    HU(rows.count);for(NSArray *row in rows){float xyzy[6];for(int c=0;c<6;c++)xyzy[c]=[row[c] floatValue];CC_SHA256_Update(&HX,xyzy,sizeof(xyzy));}
}
static void HDone(void){
    uint8_t d[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(d,&HX);printf("HORIZON-DIGEST ");for(int i=0;i<CC_SHA256_DIGEST_LENGTH;i++)printf("%02x",d[i]);puts("");
}
