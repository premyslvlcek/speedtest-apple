# App icon

The Lopecast icon is a mesh gauge in the Silverden style: a triangulated ring that rises from violet to cyan, a needle
at its peak and Silverden's diamond eye on the needle. Colours are the Silverden tokens `void` #010310, `cyan`
#00f0fc, `blue` #1673e4 and `violet` #a035f8.

`icon.py` draws it and writes the four SVGs here (iOS light, dark and tinted; the Mac icon in its rounded square).
To update the asset catalog:

```sh
cd docs/icon && python3 icon.py
for f in light dark tinted mac; do qlmanage -t -s 1024 -o . final-$f.svg; done
A=../../SpeedTest/Assets.xcassets/AppIcon.appiconset
for f in light dark tinted; do magick final-$f.svg.png -alpha off PNG24:final-$f.png; done
cp final-light.png $A/AppIcon.png; cp final-dark.png $A/AppIcon-Dark.png; cp final-tinted.png $A/AppIcon-Tinted.png
magick final-mac.svg.png \( -size 1024x1024 xc:black -fill white -draw "roundrectangle 100,100,923,923,185,185" \) \
  -alpha off -compose CopyOpacity -composite final-mac.png
for s in 16 32 128 256 512; do
  magick final-mac.png -resize ${s}x${s} $A/AppIcon-mac-${s}@1x.png
  magick final-mac.png -resize $((s*2))x$((s*2)) $A/AppIcon-mac-${s}@2x.png
done
rm final-*.png
```

Quick Look renders through WebKit, which keeps the gradient; ImageMagick's own SVG renderer drops it.
