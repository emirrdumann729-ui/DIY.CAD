"""kaynak/ içindeki parçaları tek dosyada birleştirir: ../yazarlari-kesfet.html"""
import base64, pathlib
K = pathlib.Path(__file__).resolve().parent
oku = lambda *a: "\n".join((K / f).read_text("utf-8").strip() for f in a)
EXT = "U+0100-02BA,U+02BD-02C5,U+02C7-02CC,U+02CE-02D7,U+02DD-02FF,U+0304,U+0308,U+0329,U+1D00-1DBF,U+1E00-1E9F,U+1EF2-1EFF,U+2020,U+20A0-20AB,U+20AD-20C0,U+2113,U+2C60-2C7F,U+A720-A7FF"
LAT = "U+0000-00FF,U+0131,U+0152-0153,U+02BB-02BC,U+02C6,U+02DA,U+02DC,U+2000-206F,U+20AC,U+2122,U+2191,U+2193,U+2212,U+2215,U+FEFF,U+FFFD"
yt = ""
for ad, dosya, ag in (("Baloo 2 Variable", "baloo-2", "400 800"), ("Nunito Variable", "nunito", "200 1000")):
    for ek, aralik in (("latin-ext", EXT), ("latin", LAT)):
        b = base64.b64encode((K / "yazitipi" / f"{dosya}-{ek}-wght-normal.woff2").read_bytes()).decode()
        yt += f'@font-face{{font-family:"{ad}";font-weight:{ag};font-display:swap;src:url(data:font/woff2;base64,{b}) format("woff2");unicode-range:{aralik}}}\n'
h = (K / "sablon.html").read_text("utf-8")
for im, v in (("YAZITIPI", yt), ("STIL", oku("stil.css")), ("ICERIK", oku("icerik1.txt", "icerik2.txt", "icerik3.txt")), ("TURLER", oku("turler.txt")), ("KOD", oku("veri.js", "cizim.js", "uygulama.js"))):
    h = h.replace(f"/*{im}*/", v, 1)
c = K.parent / "yazarlari-kesfet.html"
c.write_text(h, "utf-8")
print(c, c.stat().st_size // 1024, "KB")
