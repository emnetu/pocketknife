#!/bin/bash
# The song is turned down a hair, so its loudest hits stay clear of clipping when a site squeezes it again.
# final.sh NAME LENGTH WIDTH SONG [tall]: renders in two halves, joins them with the song, and writes a master and a half-size copy to $DEMO/out.
set -e; cd "${DEMO:?}"; N=$1; L=$2; W=$3; A=$4; H=$(python3 -c "print(round($L*30)/60)"); mkdir -p cut out
./demo render 0 $H cut/$N-1.mov $W $5 & ./demo render $H $L cut/$N-2.mov $W $5 & wait
printf "file '%s'\nfile '%s'\n" $N-1.mov $N-2.mov > cut/$N.txt
C="-color_primaries bt709 -color_trc bt709 -colorspace bt709 -movflags +faststart -af volume=-1.4dB -c:a aac -b:a 320k"
ffmpeg -v error -y -f concat -safe 0 -i cut/$N.txt -i "$A" -c:v hevc_videotoolbox -b:v 60M -tag:v hvc1 -pix_fmt yuv420p $C out/$N.mp4
ffmpeg -v error -y -f concat -safe 0 -i cut/$N.txt -i "$A" -vf "scale=iw/2:-2:flags=lanczos" -c:v libx264 -preset medium -crf 18 -maxrate ${RATE:-3600k} -bufsize 8M -pix_fmt yuv420p $C out/$N-small.mp4
rm cut/$N-1.mov cut/$N-2.mov cut/$N.txt; ls -la out
