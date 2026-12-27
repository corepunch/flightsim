static void CheckBend(id<MTLDevice> device) {
    simd_float2 points[]={{-78,-24},{-13,-24},{19,-10},{40,20},{45,65}},across[4],miter[5];
    for(int i=0;i<4;i++){simd_float2 u=simd_normalize(points[i+1]-points[i]);across[i]=(simd_float2){u.y,-u.x};}
    miter[0]=across[0];miter[4]=across[3];
    for(int i=1;i<4;i++){simd_float2 u=simd_normalize(across[i-1]+across[i]);miter[i]=u/simd_dot(u,across[i]);}
    RailMember parts[20];
    for(int i=0;i<4;i++)for(int k=0;k<5;k++) {
        float offset[]={0,-1.43f,-1.43f,1.43f,1.43f},width[]={2.88f,.14f,.27f,.14f,.27f},depth[]={.12f,.68f,.07f,.68f,.07f};
        simd_float2 a=points[i]+miter[i]*offset[k],b=points[i+1]+miter[i+1]*offset[k];
        simd_float3 p={a.x,6,a.y},q={b.x,6,b.y};
        float length=simd_distance(p,q);
        simd_float3 z=(q-p)/length,y={0,1,0},x=simd_cross(y,z);
        parts[i*5+k]=(RailMember){.center=(p+q)/2,.size={width[k],depth[k],length},.axes={x,y,z},
            .startAcross={miter[i].x,0,miter[i].y},.endAcross={miter[i+1].x,0,miter[i+1].y},
            .slot=LCRailGirder,.divisions={1,1,1},.mitred=YES};
    }
    LCRailInstances *renderer=[[LCRailInstances alloc] initWithDevice:device];
    NSData *surface=[renderer surfaces:@[[NSData dataWithBytes:parts length:sizeof(parts)]]].firstObject;
    ReviewRequire(surface.length==320*sizeof(MeshPickableVertex),@"Incomplete curve");
    const MeshPickableVertex *out=surface.bytes;
    int errors=0;
    for(int i=0;i<20;++i) {
        RailMember m=parts[i];simd_float3 x=m.axes.columns[0],y=m.axes.columns[1],z=m.axes.columns[2],size=m.size;
        struct Face {simd_float3 normal,u,v; float depth,width,height;} faces[]={
            {x,y,z,size.x,size.y,size.z},{-x,-y,z,size.x,size.y,size.z},
            {y,z,x,size.y,size.z,size.x},{-y,-z,x,size.y,size.z,size.x}};
        for(int j=0;j<4;++j)for(int r=0;r<2;++r)for(int c=0;c<2;++c) {
            struct Face f=faces[j];
            simd_float3 origin=m.center+(f.normal*f.depth-f.u*f.width-f.v*f.height)/2;
            simd_float3 p=origin+f.u*(c*f.width)+f.v*(r*f.height);
            simd_float3 local=p-m.center;
            float t=simd_dot(local,z)/size.z+.5f;
            simd_float3 across=m.startAcross+(m.endAcross-m.startAcross)*t;
            if(i==10 && j==0 && r==1 && c==0)printf("TEST cpu origin=%a,%a p=%a,%a xz=%a,%a t=%a across=%a,%a product=%a final=%a\n",origin.x,origin.z,p.x,p.z,simd_dot(local,x),simd_dot(local,z),t,across.x,across.z,(across.z-x.z)*simd_dot(local,x),p.z+(across.z-x.z)*simd_dot(local,x));
            p+=(across-x)*simd_dot(local,x);
            if(i==10 && j==0 && r==1 && c==0)printf("TEST gpu row=%a,%a,%a,%a,%a\n",out->xyz[0],out->xyz[1],out->xyz[2],out->uv[0],out->uv[1]);
            for(int d=0;d<3;++d)if(p[d]!=out->xyz[d]){
                printf("TEST bend member=%d f=%d row=%d col=%d axis=%d t=%a expected=%a got=%a diff=%g\n",i,j,r,c,d,t,p[d],out->xyz[d],out->xyz[d]-p[d]);
                ++errors;
            }
            ++out;
        }
    }
    printf("TEST bend errors=%d\n",errors);
}
