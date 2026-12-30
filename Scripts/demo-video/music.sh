#!/bin/bash
# The song for a cut: from the end of the pause at 0:14.234, then, at an exact bar, into its own quiet ending. music.sh SPLICE LENGTH OUT
# JUMP="AT BY" skips BY seconds of the song at AT, for a shorter cut.
set -e; T="${TRACK:?path to the track}"; S=$1; L=$2; O=$3
python3 - "$T" "$S" "$L" "$O" <<'P'
import sys,subprocess,numpy as np,wave
t,s,l,o=sys.argv[1],float(sys.argv[2]),float(sys.argv[3]),sys.argv[4]; r=48000
a=np.frombuffer(subprocess.run(['ffmpeg','-v','error','-i',t,'-f','f32le','-ac','2','-ar',str(r),'-'],stdout=subprocess.PIPE).stdout,np.float32).reshape(-1,2).astype(float)
n=int(l*r); out=np.zeros((n,2)); first=a[int(14.234*r):int(14.234*r)+n]; out[:len(first)]=first; j=__import__("os").environ.get("JUMP","").split(); lead=int(14.234*r); f=int(.012*r)
if j:
    c=int(float(j[0])*r); lead+=int(float(j[1])*r); w=np.cos(np.linspace(0,np.pi/2,f))[:,None]; new=a[lead+c:lead+n]; e=out[c:c+f].copy(); out[c:]=0; out[c:c+len(new)]=new; out[c:c+f]=e*w+out[c:c+f]*np.sqrt(1-w*w)
if s>0:
    k=int(s*r); f=int(.012*r); tail=a[int(float(__import__("os").environ.get("FROM","115.618"))*r):][:n-k]; out[k:]=0; out[k:k+len(tail)]=tail; e=a[lead+k:lead+k+f]; w=np.cos(np.linspace(0,np.pi/2,f))[:,None]; out[k:k+f]=e*w+out[k:k+f]*np.sqrt(1-w*w)
z=int(.02*r); out[:z]*=np.linspace(0,1,z)[:,None]; z=int(float(__import__("os").environ.get("FADE",".5" if s>0 else ".25"))*r); out[-z:]*=(np.cos(np.linspace(0,np.pi,z))[:,None]+1)/2
w=wave.open(o,'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(r); w.writeframes((np.clip(out,-1,1)*32767).astype('<i2').tobytes()); w.close()
P
