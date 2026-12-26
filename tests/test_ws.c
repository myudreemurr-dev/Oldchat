#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "ws.h"
int main(void){
  size_t sizes[]={0,5,125,126,65535,65536,200000}; uint8_t m[4]={1,2,3,4};
  for(int k=0;k<7;k++){size_t n=sizes[k]; uint8_t*d=malloc(n+1),*o=malloc(n+14),*s=malloc(n+14);
    memset(d,'a',n); size_t len=ws_encode(o,1,d,n,m);
    /* version serveur : meme entete sans masque */
    size_t h=len-n-4; memcpy(s,o,h); s[1]&=0x7f; memcpy(s+h,d,n);
    int fin,op; size_t off,pl;
    assert(ws_parse(s,h+n,&fin,&op,&off,&pl)==(long)(h+n)&&fin==1&&op==1&&pl==n&&off==h);
    for(size_t c=0;c<h+n && c<20;c++) assert(ws_parse(s,c,&fin,&op,&off,&pl)==0);
    assert(ws_parse(o,len,&fin,&op,&off,&pl)==-1);
    for(size_t i=0;i<n;i++) assert((o[h+4+i]^m[i%4])==d[i]);}
  puts("WS OK");}
