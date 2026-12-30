// Offline diffuse bake. One BVH per detail level, no runtime occlusion or wear shader.
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

using V = float __attribute__((ext_vector_type(3)));
using std::min;
using std::max;
static float dot(V a,V b) { return a.x*b.x+a.y*b.y+a.z*b.z; }
static V cross(V a,V b) { return a.yzx*b.zxy-a.zxy*b.yzx; }
static V unit(V a) { return a/std::sqrt(dot(a,a)); }
static float sat(float a) { return std::clamp(a,0.f,1.f); }
static V mix(V a,V b,float t) { return a+(b-a)*t; }

struct Vertex {
    float x,y,z,nx,ny,nz,u,v,r,g,b,material,s,t;
    V pos() const { return {x,y,z}; }
};
struct Face { Vertex p[3]; float wear[3]; };
static_assert(sizeof(Face)==45*sizeof(float));
struct Triangle { V p,e,f,center; };
struct Node {
    V lo,hi;
    int start,end,left,right;
};

struct Scene {
    std::vector<Triangle> triangles;
    std::vector<Node> nodes;
    int build(int start,int end) {
        V lo=1e6f,hi=-1e6f;
        for(int i=start;i<end;++i) {
            auto &t=triangles[i];
            for(V p:{t.p,t.p+t.e,t.p+t.f})
                for(int j=0;j<3;++j) { lo[j]=min(lo[j],p[j]); hi[j]=max(hi[j],p[j]); }
        }
        int index=nodes.size();
        nodes.push_back({lo,hi,start,end,-1,-1});
        if(end-start>6) {
            V span=hi-lo;
            int k=span.y>span.x?1:0;
            if(span.z>span[k]) k=2;
            int mid=(start+end)/2;
            std::nth_element(triangles.begin()+start,triangles.begin()+mid,triangles.begin()+end,
                [k](const Triangle &a,const Triangle &b){return a.center[k]<b.center[k];});
            int left=build(start,mid),right=build(mid,end);
            nodes[index].left=left;
            nodes[index].right=right;
        }
        return index;
    }

    bool blocked(int index,V origin,V dir,V inv,float reach) const {
        auto &node=nodes[index];
        V a=(node.lo-origin)*inv,b=(node.hi-origin)*inv;
        float enter=max(max(min(a.x,b.x),min(a.y,b.y)),max(0.f,min(a.z,b.z)));
        float leave=min(min(max(a.x,b.x),max(a.y,b.y)),max(a.z,b.z));
        if(enter>leave || enter>=reach) return false;
        if(node.left>=0) {
            return blocked(node.left,origin,dir,inv,reach) || blocked(node.right,origin,dir,inv,reach);
        }
        for(int i=node.start;i<node.end;++i) {
            auto &t=triangles[i];
            V h=cross(dir,t.f),s=origin-t.p;
            float det=dot(t.e,h);
            if(std::abs(det)<1e-10f) continue;
            float u=dot(s,h)/det;
            if(u<0 || u>1) continue;
            V q=cross(s,t.e);
            float v=dot(dir,q)/det;
            if(v<0 || u+v>1) continue;
            float d=dot(t.f,q)/det;
            if(d>.0003f && d<reach) return true;
        }
        return false;
    }

    float visibility(V p,V n,bool local) const {
        constexpr int count=192;
        static const auto rays=[] {
            std::array<V,count> ray;
            for(int i=0;i<count;++i) {
                float a=i*2.39996323f,r=std::sqrt((i+.5f)/count);
                ray[i]={r*std::cos(a),r*std::sin(a),std::sqrt(1-r*r)};
            }
            return ray;
        }();
        V u=unit(cross(n,std::abs(n.y)<.89f?V{0,1,0}:V{1,0,0})),v=cross(n,u);
        V origin=p+n*.0012f;
        // The ground at y=0 is opaque in both modes. Buildings also get
        // diffuse bounce from distant surfaces. Sample the ray length
        // independently of direction for a soft three-metre falloff.
        int sample=0;
        float open=0, total=0;
        for(V r:rays) {
            V d=u*r.x+v*r.y+n*r.z;
            // A broad overhead light field favours the zenith over grazing
            // directions. Mirror its weights for the blocked lower hemisphere.
            float weight=.2f+.8f*d.y*d.y;
            total+=weight;
            float reach=local ? 3.f*((sample++*73)%count+.5f)/count : INFINITY;
            if(d.y<=0 && (!local || origin.y+d.y*reach<=0)) continue;
            if(!blocked(0,origin,d,1.f/(d+1e-12f),reach)) open+=weight;
        }
        return open/total;
    }
};

static float hash(int x,int y,int z) {
    unsigned h=x*0x85ebca77u+y*0x9e3779b9u+z*0xc2b2ae3du;
    h=(h^(h>>16))*0x7feb352du;
    h=(h^(h>>15))*0x846ca68bu;
    return (h^(h>>16))*(1.f/4294967296.f);
}
static float noise(V p) {
    V cell={std::floor(p.x),std::floor(p.y),std::floor(p.z)};
    V f=p-cell;
    f=f*f*(3.f-2.f*f);
    float value=0;
    for(int k=0;k<2;k++) for(int j=0;j<2;j++) {
        float a=hash(cell.x,cell.y+j,cell.z+k),b=hash(cell.x+1,cell.y+j,cell.z+k);
        value+=(a+(b-a)*f.x)*(j?f.y:1-f.y)*(k?f.z:1-f.z);
    }
    return value;
}

// Masks are already antialiased at the final texel size. Measure the two
// binding axes in the packed chart so a rotated or leaning book reads the
// same way without scaling its type.
struct Label {
    enum Design : unsigned { Book, News, Stop, Phone, Dial };
    unsigned design;
    unsigned width,height;
    std::vector<unsigned char> coverage;
    float ink(const Face &face,float u,float down,float center=.45f) const {
        float across=0,length=0;
        for(int i=0;i<3;i++) {
            const auto &a=face.p[i],&b=face.p[(i+1)%3];
            float pixels=std::hypot(a.s-b.s,a.t-b.t);
            if(a.v==b.v) across=pixels/std::abs(a.u-b.u);
            if(a.u==b.u) length=pixels/std::abs(a.v-b.v);
        }
        // A book title runs down the spine. Other panels read across.
        float dx=design==Book ? (down-center)*length : (u-.5f)*across;
        float dy=design==Book ? (.5f-u)*across : (down-center)*length;
        int x=std::lround(dx)+int(width/2);
        int y=std::lround(dy)+int(height/2);
        if(x<0 || y<0 || x>=int(width) || y>=int(height)) return 0;
        return coverage[y*width+x]/255.f;
    }
    V print(const Face &face,V ground,float u,float v) const {
        const V navy={.014f,.043f,.058f},paper={.90f,.83f,.68f},teal={.018f,.195f,.225f};
        const float x=std::abs(u-.5f),y=1-v;
        if(design==News) {
            if(y<.26f) return mix(ground,navy,ink(face,u,y,.14f));
            if(x>.45f || y>.95f) return ground;
            if(y<.29f || (y>.62f && y<.65f)) return navy;
            // Small halftone skyline, deck and four narrow columns.
            if(y<.59f && u<.47f) {
                float roof=.36f+.13f*hash(int(u*24),1,0);
                return ground*(y<roof ? .58f : .07f+.21f*hash(int(u*48),int(y*40),2));
            }
            if(y<.36f && u>.5f) return navy;
            float line=std::fmod(y,.064f);
            return line<.029f && std::abs(std::fmod(u,.25f)-.125f)<.098f ? ground*.22f : ground;
        }
        if(design==Stop) {
            if(x>.46f || y<.036f || y>.964f) return ground;
            if(x>.43f || y<.058f || y>.942f) return paper;
            if(y>.71f) return mix(teal,paper,ink(face,u,y,.82f));
            bool tyre=std::abs(x-.212f)<.054f && y>.54f && y<.658f;
            bool body=x<.31f && y>.135f && y<.60f && x+std::abs(y-.37f)<.48f;
            if(!body && !tyre) return teal;
            if((x<.255f && y>.235f && y<.414f) || (x<.13f && y>.165f && y<.2f)) return teal;
            if(std::hypot(x-.217f,y-.505f)<.038f) return navy;
            return paper;
        }
        if(design==Phone) {
            if(x>.34f && x<.45f && std::abs(y-.5f)<.11f) return teal;
            return mix(ground,navy,ink(face,u,y,.50f));
        }
        if(design==Dial) {
            if(x>.42f || y<.105f || y>.68f) return ground;
            if(std::abs(u-.51f-.32f*(y-.66f))<.055f) return {.8f,.04f,.012f};
            return y<.32f && std::fmod(u*5,1.f)<.45f ? navy : paper;
        }
        std::abort();
    }
};

static V binding(const Face &face,const Label &label,int style,V cloth,float u,float down) {
    V gold={.89f,.56f,.19f},ivory={.88f,.77f,.54f},ink={.016f,.008f,.005f};
    float rim=min(u,1-u),end=min(down,1-down);
    bool light=cloth.x>.5f;
    V foil=light ? ink : style%2 ? ivory : gold;
    V ground=cloth;
    if(style==1 && down>.105f && down<.79f) {
        ground=ivory;
        foil=ink;
    }
    if(style==2 && down>.115f && down<.78f) ground*=.41f;
    if(end<.022f || (style!=3 && std::abs(end-.065f)<.011f))
        ground=light ? ink : gold;
    if(style==2 && (std::abs(down-.11f)<.012f || std::abs(down-.79f)<.012f))
        ground=gold;
    if(style!=1 && std::abs(u-.5f)+4*std::abs(down-.858f)<.14f)
        ground=light ? ink : ivory;
    float coverage=label.ink(face,u,down);
    return mix(ground,foil,coverage)*(.50f+.50f*sat(rim*5));
}

// All irregularities live in object space so a runoff streak crosses UV seams.
static V finish(const Face &face,V weight,V p,float edge,const std::vector<Label> &labels) {
    const auto &f=face.p[0];
    V color={f.r,f.g,f.b};
    float cloud=noise(p*5.9f),grain=noise(p*69.f),fleck=noise(p*144.f);
    float dirt=(1-sat(p.y*4.8f))*(.2f+.8f*cloud);
    float abrasion=sat((.53f*grain+.27f*cloud+.2f*fleck-.48f)*5.f);
    if(f.material>=5) {
        float u=0,v=0;
        for(int i=0;i<3;i++) { u+=weight[i]*face.p[i].u; v+=weight[i]*face.p[i].v; }
        if(f.material==5) {
            // Cloth board with a pressed hinge and an inset border.
            float margin=min(min(u,1-u),min(v,1-v));
            color*=1-.47f*sat(1-std::abs(u-.07f)*19);
            if(std::abs(margin-.14f)<.024f) color=mix(color,V{.85f,.565f,.17f},.56f);
        } else if(f.material==6) {
            float paper=sat((min(u,1-u)-.09f)*19)*sat((.97f-v)*24);
            V pages=V{.81f,.686f,.475f}*(.85f+.25f*noise(V{u*23,0,0}));
            color=mix(color,pages,paper);
        } else {
            unsigned id=unsigned(f.material)-7;
            const auto &label=labels.at(id);
            color=label.design==Label::Book ? binding(face,label,id%4,color,u,1-v)
                                            : label.print(face,color,u,v);
        }
        color*=.81f+.12f*cloud+.15f*grain+.10f*fleck;
    } else if(f.material==3) {
        color*=.893f+.085f*cloud+.093f*grain+.045f*fleck;
        color+=edge*.009f;
    } else {
        float runoff=noise(p*V{37,4,37});
        color*=.76f+.17f*cloud+.16f*grain+.095f*fleck-.18f*dirt*runoff;
        float chips=sat((edge*.66f+.18f*dirt+abrasion*.59f+.14f*runoff-.84f)*5);
        // Dark oxide stays dark when scratched. Bright enamel exposes bare metal.
        float contrast=sat(3.f*max({f.r,f.g,f.b}));
        V exposed=mix(V{.092f,.047f,.023f},V{.36f,.345f,.313f},sat(grain*2-.42f));
        color=mix(color,exposed,chips*(.11f+.7f*contrast));
        color+=edge*V{.013f,.011f,.009f};
    }
    return color*(1-.31f*dirt);
}

struct Pixel {
    float cost=1e6f;
    int face=-1;
    V weights;
};

static void bake(std::vector<Face> &faces,int size,std::vector<unsigned char> &out,const std::vector<Label> &labels) {
    std::vector<Pixel> pixels(size*size);
    for(int i=0;i<(int)faces.size();i++) {
        const auto &f=faces[i];
        auto &a=f.p[0],&b=f.p[1],&c=f.p[2];
        float ds=b.s-a.s,dt=b.t-a.t,es=c.s-a.s,et=c.t-a.t;
        float det=ds*et-es*dt;
        if(std::abs(det)<1e-8f) std::abort();
        int x0=max(0,(int)min({a.s,b.s,c.s})-3),x1=min(size-1,(int)max({a.s,b.s,c.s})+3);
        int y0=max(0,(int)min({a.t,b.t,c.t})-3),y1=min(size-1,(int)max({a.t,b.t,c.t})+3);
        for(int y=y0;y<=y1;++y) for(int x=x0;x<=x1;++x) {
            float s=x+.5f-a.s,t=y+.5f-a.t;
            float u=(s*et-t*es)/det,v=(t*ds-s*dt)/det;
            V weights={1-u-v,u,v};
            float cost=0;
            if(min({weights.x,weights.y,weights.z})<0) {
                // Pick the nearest point on the edge for filtered chart padding.
                cost=1e5f;
                for(int j=0;j<3;j++) {
                    int k=(j+1)%3;
                    float dx=f.p[k].s-f.p[j].s,dy=f.p[k].t-f.p[j].t;
                    float px=x+.5f-f.p[j].s,py=y+.5f-f.p[j].t;
                    float r=sat((px*dx+py*dy)/(dx*dx+dy*dy));
                    px-=r*dx; py-=r*dy;
                    if(px*px+py*py<cost) {
                        cost=px*px+py*py;
                        weights=0.f; weights[j]=1-r; weights[k]=r;
                    }
                }
            }
            auto &pixel=pixels[y*size+x];
            if(cost<=9 && cost<pixel.cost) pixel={cost,i,weights};
        }
    }
    for(int i=0;i<size*size;++i) {
        const auto &pixel=pixels[i];
        if(pixel.face<0) continue;
        auto &f=faces[pixel.face];
        V p=0.f;
        for(int j=0;j<3;j++) {
            auto &v=f.p[j];
            p+=pixel.weights[j]*v.pos();
        }
        float edge=0;
        for(int j=0;j<3;j++) if(f.wear[j]>0) {
            V a=f.p[(j+1)%3].pos(),b=f.p[(j+2)%3].pos(),h=cross(p-a,unit(b-a));
            edge=max(edge,f.wear[j]*sat(1-std::sqrt(dot(h,h))/.019f));
        }
        V color=finish(f,pixel.weights,p,edge,labels);
        for(int j=0;j<3;j++) out[i*3+j]=std::round(255*std::pow(sat(color[j]),1.f/2.2f));
    }
}

// Shared texels describe only the finish. Trace every physical copy against
// the complete assembly, including copies that do not own an atlas island.
static bool vertex_visibility(unsigned count,bool local) {
    unsigned nf;
    if(!count || count>65536 || fread(&nf,sizeof nf,1,stdin)!=1 || !nf || nf>65535) return false;
    Scene scene;
    for(unsigned i=0;i<nf;i++) {
        float p[9];
        if(fread(p,sizeof p,1,stdin)!=1) return false;
        V a={p[0],p[1],p[2]},b={p[3],p[4],p[5]},c={p[6],p[7],p[8]};
        scene.triangles.push_back({a,b-a,c-a,(a+b+c)/3});
    }
    scene.build(0,scene.triangles.size());
    std::vector<unsigned char> shade(count);
    for(auto &value:shade) {
        float q[6];
        if(fread(q,sizeof q,1,stdin)!=1) return false;
        V p={q[0],q[1],q[2]},n={q[3],q[4],q[5]};
        value=std::lround(255*scene.visibility(p,unit(n),local));
    }
    return fwrite(shade.data(),1,count,stdout)==count;
}

// Lattice periods are integer numbers of cells. Wrapping the neighbours
// before interpolation keeps the value and slope continuous at the UV seam.
static float periodic(float u,float v,int nx,int ny,int seed) {
    float x=u*nx,y=v*ny;
    int i=int(std::floor(x)),j=int(std::floor(y));
    x-=i; y-=j;
    x=x*x*(3-2*x); y=y*y*(3-2*y);
    auto row=[&](int k) {
        k=(k%ny+ny)%ny;
        int l=(i%nx+nx)%nx;
        return hash(l,k,seed)*(1-x)+hash((l+1)%nx,k,seed)*x;
    };
    return row(j)*(1-y)+row(j+1)*y;
}

static V finishTile(unsigned kind,V base,float u,float v) {
    if(kind==20 || kind==21) {
        // A 64 px tile spans four vertical boards. Bake the recess and
        // the two edge bevels into the finish without changing the silhouette.
        int board=int(u*4);
        float s=u*4-board;
        const float tone[]={1.04f,.93f,1.08f,.96f};
        float edge=std::min(s,1-s)*16;
        float bevel=edge<1 ? .075f : edge<2 ? (s<.5f ? 1.36f : .63f) : 1.f;
        V surface=kind==21 ? finishTile(0,base,v,u) : finishTile(11,base,u,v);
        return surface*(tone[board]*bevel);
    }
    float dust=periodic(u,v,128,128,11)-.5f;
    float cloud=periodic(u,v,5,6,17)-.5f;
    float grain=periodic(u,v,55,49,21)-.5f;
    if(kind<=2) {
        // Warm heartwood, cool pale fibres and dark open pores. Each
        // finish has its own ring spacing, hue range and grain direction.
        int seed=31+int(kind)*13;
        bool coarse=kind==1;
        float bend=(periodic(u,v,3,6,seed)-.5f)*(coarse?.064f:.031f);
        float wave=v+bend+.009f*(periodic(u,v,9,13,seed+1)-.5f);
        float streak=periodic(u,wave,coarse?4:7,coarse?29:49,seed+2)-.5f;
        float pore=periodic(u,wave,19,100,seed+3)-.5f;
        float rings=std::sin(6.2831853f*(wave*(coarse?13:24)+.4f*streak));
        float fibre=(coarse?.73f:.41f)*streak+.38f*pore+.10f*dust+.12f*cloud+
                    (coarse?.13f:.06f)*rings;
        V sap=base*V{1.46f,1.79f,2.37f}+V{.013f,.009f,.004f};
        V heart=base*V{.72f,.42f,.27f};
        V tone=mix(base,sap,sat(fibre*1.9f));
        tone=mix(tone,heart,sat(-fibre*2.35f));
        return tone*(1-.38f*sat((-pore+.12f*grain-.31f)*8));
    }
    if(kind==3) {
        // A 1.6 m repeat at 160 texels/m. Keep the thread pitch and
        // introduce slower changes of pile direction across the larger tile.
        float nap=periodic(u,v,10,12,22)-.5f;
        float yarn=periodic(u,v,110,98,23)-.5f;
        float lint=periodic(u,v,256,256,24)-.5f;
        float weave=std::cos(6.2831853f*(u+v)*90);
        return base*(1+.16f*cloud+.32f*nap+.35f*yarn+.23f*lint+.065f*weave)
               +V{.004f,.012f,.02f}*sat(lint);
    }
    if(kind==19) {
        // Woven stepped lozenges at 20 cm intervals with a smaller,
        // contrasting centre. The staggered rows wrap on both axes.
        auto diamond=[](float x,float y) {
            return std::abs(x-std::round(x))+std::abs(y-std::round(y));
        };
        float a=diamond(4*u,4*v),b=diamond(4*u+.5f,4*v+.5f);
        float d=min(a,b);
        V linen={.51f,.37f,.19f},pine={.037f,.075f,.058f};
        V yarn=mix(base,pine,sat((d-.32f)*9));
        yarn=mix(yarn,linen,.69f*sat((.064f-std::abs(d-.31f))*21));
        yarn=mix(yarn,a<b?V{.44f,.13f,.051f}:linen,sat((.185f-d)*14));
        yarn=mix(yarn,pine,sat((.075f-d)*20));
        return yarn*(1+.18f*cloud+.37f*dust+.27f*grain+.08f*std::cos(6.2831853f*54*(u-v)));
    }
    if(kind==4) return base*(1+.36f*cloud+.24f*grain+.11f*dust)+V{.009f,.004f,.003f}*sat(grain);
    float scratches=sat((periodic(u,v,9,104,61)-.86f)*9.f);
    float wear=sat((grain+.35f*dust-.41f)*10);
    return mix(base*(1+.14f*cloud+.15f*grain+.12f*dust),V{.34f,.31f,.29f},.12f*wear+.14f*scratches);
}

static bool tile() {
    unsigned kind,size;
    float rgb[3];
    if(fread(&kind,4,1,stdin)!=1 || fread(&size,4,1,stdin)!=1 ||
       fread(rgb,4,3,stdin)!=3 || (size!=64 && size!=128 && size!=256)) return false;
    std::vector<unsigned char> pixels(size*size*3);
    for(unsigned y=0;y<size;y++) for(unsigned x=0;x<size;x++) {
        V value=finishTile(kind,V{rgb[0],rgb[1],rgb[2]},(x+.5f)/size,(y+.5f)/size);
        for(int i=0;i<3;i++) pixels[3*(y*size+x)+i]=std::lround(255*std::pow(sat(value[i]),1.f/2.2f));
    }
    return fwrite(pixels.data(),1,pixels.size(),stdout)==pixels.size();
}

int main(int argc,char **argv) {
    bool local=argc==2 && !std::strcmp(argv[1],"--building-visibility");
    if(local || (argc==2 && !std::strcmp(argv[1],"--visibility"))) {
        unsigned count;
        return fread(&count,sizeof count,1,stdin)==1 && vertex_visibility(count,local) ? 0 : 1;
    }
    if(argc==2 && !std::strcmp(argv[1],"--tile")) return tile() ? 0 : 1;
    unsigned header[2];
    if(fread(header,sizeof header,1,stdin)!=1 || (header[0]!=128 && header[0]!=256 && header[0]!=512)) return 1;
    std::vector<unsigned char> out(header[0]*header[0]*3,60);
    unsigned labelCount;
    if(fread(&labelCount,sizeof labelCount,1,stdin)!=1 || labelCount>256) return 1;
    std::vector<Label> labels(labelCount);
    for(auto &label:labels) {
        if(fread(&label.design,sizeof(unsigned),1,stdin)!=1 || label.design>Label::Dial) return 1;
        unsigned size[2];
        if(fread(size,sizeof size,1,stdin)!=1 || size[0]>512 || size[1]>512) return 1;
        label.width=size[0];
        label.height=size[1];
        label.coverage.resize(label.width*label.height);
        if(!label.coverage.empty() && fread(label.coverage.data(),1,label.coverage.size(),stdin)!=label.coverage.size()) return 1;
    }
    if(!header[1] || header[1]>65535) return 1;
    std::vector<Face> faces(header[1]);
    if(fread(faces.data(),sizeof(Face),faces.size(),stdin)!=faces.size()) return 1;
    bake(faces,header[0],out,labels);
    if(fwrite(out.data(),1,out.size(),stdout)!=out.size()) return 1;
    return 0;
}
