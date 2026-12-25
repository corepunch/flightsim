#include "../../sources/render/ColorKTX.h"
#include <stdio.h>
#include <stdlib.h>
#include <assert.h>
int main(int argc,char **argv){
    assert(argc>1);
    for(int i=1;i<argc;i++){
        FILE *f=fopen(argv[i],"rb"); assert(f);fseek(f,0,SEEK_END);long n=ftell(f);rewind(f);
        unsigned char *p=calloc(n+1,1);assert(p);assert(fread(p,1,n,f)==(size_t)n);fclose(f);
        RenderColorKTX parsed;assert(RenderReadColorKTX(p,n,&parsed));
        assert(parsed.width && parsed.height && parsed.width<=512 && parsed.height<=512);
        if(strstr(argv[i],".plate.ktx")){
            assert(parsed.role==RenderColorCalibratedPlate && strlen(parsed.equivalentPixels)==64);
            // A correctly shaped ASTC chain is not proof of no backdrop conversion.
            uint8_t *proof=NULL;const char word[]="CorePunch.equivalentPixels";
            for(long x=64;x+(long)sizeof(word)<n;x++)if(!memcmp(p+x,word,sizeof(word))){proof=p+x+sizeof(word);break;}
            assert(proof);uint8_t keep=*proof;*proof='G';assert(!RenderReadColorKTX(p,n,&parsed));*proof=keep;
        }else assert(parsed.role==RenderColorSurface && !parsed.equivalentPixels[0]);
        assert(!RenderReadColorKTX(p,n-1,&parsed));assert(!RenderReadColorKTX(p,n+1,&parsed));
        static const int offsets[]={0,12,16,20,24,28,32,44,48,52,56,60,64,70};
        for(unsigned j=0;j<sizeof(offsets)/sizeof(offsets[0]);j++){
            unsigned k=offsets[j];p[k]^=1;assert(!RenderReadColorKTX(p,n,&parsed));p[k]^=1;
        }
        free(p);
    }
    printf("%d KTX files, complete mip chains + negative cases passed\n",argc-1);
}

