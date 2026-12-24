/* Replace selected 8x8 coefficient blocks; unchanged texture pixels stay bit-exact.
 * Only 4:4:4, matching dimensions/quantization accepted. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <jpeglib.h>
#define CHECK(c) do{if(!(c)){fprintf(stderr,"splice failed at %d: %s\n",__LINE__,#c);return 2;}}while(0)
int main(int argc,char **argv){
 CHECK(argc==5);
 FILE *old=fopen(argv[1],"rb"),*replacement=fopen(argv[2],"rb"),*mask=fopen(argv[3],"rb"),*out=fopen(argv[4],"wb");
 CHECK(old&&replacement&&mask&&out);
 struct jpeg_decompress_struct a,b;
 struct jpeg_compress_struct c;
 struct jpeg_error_mgr ae,be,ce;
 a.err=jpeg_std_error(&ae); b.err=jpeg_std_error(&be); c.err=jpeg_std_error(&ce);
 jpeg_create_decompress(&a); jpeg_create_decompress(&b); jpeg_create_compress(&c);
 jpeg_stdio_src(&a,old); jpeg_stdio_src(&b,replacement);
 CHECK(jpeg_read_header(&a,TRUE)==JPEG_HEADER_OK&&jpeg_read_header(&b,TRUE)==JPEG_HEADER_OK);
 CHECK(a.image_width==b.image_width&&a.image_height==b.image_height&&a.num_components==3&&b.num_components==3);
 for(int i=0;i<3;i++){
  CHECK(a.comp_info[i].h_samp_factor==1&&a.comp_info[i].v_samp_factor==1&&b.comp_info[i].h_samp_factor==1&&b.comp_info[i].v_samp_factor==1);
  int ai=a.comp_info[i].quant_tbl_no,bi=b.comp_info[i].quant_tbl_no;
  CHECK(a.quant_tbl_ptrs[ai]&&b.quant_tbl_ptrs[bi]&&!memcmp(a.quant_tbl_ptrs[ai]->quantval,b.quant_tbl_ptrs[bi]->quantval,sizeof(a.quant_tbl_ptrs[ai]->quantval)));
 }
 jvirt_barray_ptr *X=jpeg_read_coefficients(&a),*Y=jpeg_read_coefficients(&b);
 unsigned w=a.comp_info[0].width_in_blocks,h=a.comp_info[0].height_in_blocks;
 unsigned char *m=malloc((size_t)w*h);CHECK(m&&fread(m,1,(size_t)w*h,mask)==(size_t)w*h&&fgetc(mask)==EOF);
 unsigned count=0;for(unsigned i=0;i<w*h;i++)count+=m[i]!=0;CHECK(count);
 for(int i=0;i<3;i++){
  CHECK(a.comp_info[i].width_in_blocks==w&&a.comp_info[i].height_in_blocks==h&&b.comp_info[i].width_in_blocks==w&&b.comp_info[i].height_in_blocks==h);
  for(unsigned y=0;y<h;y++){
   JBLOCKARRAY x=(*a.mem->access_virt_barray)((j_common_ptr)&a,X[i],y,1,TRUE);
   JBLOCKARRAY z=(*b.mem->access_virt_barray)((j_common_ptr)&b,Y[i],y,1,FALSE);
   for(unsigned u=0;u<w;u++)if(m[y*w+u])memcpy(x[0][u],z[0][u],sizeof(JBLOCK));
  }
 }
 jpeg_stdio_dest(&c,out);jpeg_copy_critical_parameters(&a,&c);c.optimize_coding=TRUE;jpeg_write_coefficients(&c,X);jpeg_finish_compress(&c);
 jpeg_finish_decompress(&a);jpeg_finish_decompress(&b);
 jpeg_destroy_compress(&c);jpeg_destroy_decompress(&a);jpeg_destroy_decompress(&b);free(m);
 fclose(old);fclose(replacement);fclose(mask);fclose(out);printf("changed %u/%u coefficient blocks (each component)\n",count,w*h);
 return 0;
}
