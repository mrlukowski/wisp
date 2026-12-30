// Wisp README hero. Run from repository root with: swift Tools/DrawHero.swift docs
// Expects normal.png, alert.png and icon.png in the supplied directory.
// Writes wisp-hero.png in the supplied directory. All values are illustrative.
import AppKit

let src = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "docs", isDirectory: true)
let width=1600, height=774
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let cg = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:space,
                   bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
cg.translateBy(x:0,y:CGFloat(height))
cg.scaleBy(x:1,y:-1)
NSGraphicsContext.current=NSGraphicsContext(cgContext:cg,flipped:true)
typealias P = CGPoint
typealias R = CGRect
func c(_ hex: Int, _ a: CGFloat=1) -> NSColor {
    func v(_ n:Int) -> CGFloat { CGFloat((hex >> n) & 255) / 255 }
    return NSColor(srgbRed:v(16),green:v(8),blue:v(0),alpha:a)
}
let white=c(0xFFFFFF)
func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat) -> CGPath {
    CGPath(roundedRect:R(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil)
}
func draw(_ p:CGPath,_ fill:NSColor) { cg.addPath(p);cg.setFillColor(fill.cgColor);cg.fillPath() }
func line(_ p:CGPath,_ fill:NSColor,_ width:CGFloat=1) {
    cg.addPath(p);cg.setStrokeColor(fill.cgColor);cg.setLineWidth(width);cg.strokePath()
}
func ramp(_ cols:[NSColor]) -> CGGradient {
    CGGradient(colorsSpace:space,colors:cols.map(\.cgColor) as CFArray, locations:nil)!
}
func linear(_ p:CGPath,_ cols:[NSColor],_ from:P,_ to:P) {
    cg.saveGState();cg.addPath(p);cg.clip()
    cg.drawLinearGradient(ramp(cols),start:from,end:to,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    cg.restoreGState()
}
func glow(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:NSColor){
    cg.drawRadialGradient(ramp([color,color.withAlphaComponent(0)]),startCenter:P(x:x,y:y),startRadius:0,
                          endCenter:P(x:x,y:y),endRadius:r,options:[])
}
func label(_ str:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight = .regular,_ color:NSColor = white, right:Bool=false) {
    let a:NSAttributedString = .init(string:str,attributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color])
    a.draw(at:P(x:right ? x-a.size().width : x,y:round(y-a.size().height/2)))
}
func picture(_ name:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat){
    let image=NSImage(contentsOf:src.appendingPathComponent(name+".png"))!
    image.draw(in:R(x:x,y:y,width:w,height:h),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
}
func symbol(_ name:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ color:NSColor=white){
    let conf = NSImage.SymbolConfiguration(pointSize:size,weight:.regular).applying(.init(paletteColors:[color]))
    guard let img=NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(conf) else {return}
    let s=img.size
    img.draw(in:R(x:round(x-s.width/2),y:round(y-s.height/2),width:s.width,height:s.height),
             from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
}
let back=box(0,0,1600,774,0)
linear(back,[c(0x091427),c(0x09162B),c(0x071325)],P(x:0,y:0),P(x:1450,y:774))
glow(225,280,840,c(0x06565C,0.84))
glow(1460,500,680,c(0x253974,0.78))
glow(880,45,710,c(0x165866,0.32))
for j in 0..<4 {
    let curve=CGMutablePath()
    let h=CGFloat(j)*104
    curve.move(to:P(x:0,y:130+h))
    curve.addCurve(to:P(x:1600,y:112+h/4),control1:P(x:635,y:1110+h),control2:P(x:937,y:243+h))
    curve.addLine(to:P(x:1600,y:774));curve.addLine(to:P(x:0,y:774));curve.closeSubpath()
    linear(curve,[c(0x3DFFDC,0.047),c(0x7CBBFF,0.05),c(0x6A81DB,0.09)],P(x:0,y:420),P(x:1600,y:300))
    line(curve,c(0xA1BFFF,0.04))
}
picture("icon",624,13,142,142)
label("Wisp",780,82,82,.semibold)
func tray(_ x:CGFloat,_ y:CGFloat,_ alert:Bool) {
    draw(box(x-36,y-25,72,50,16),c(0xFFFFFF,0.16))
    cg.saveGState();cg.translateBy(x:x-24,y:y-21.6);cg.scaleBy(x:2.4,y:2.4)
    if alert {
        let p=box(1.5,0.5,17,17,8.5)
        draw(p,c(0xF7262B));line(p,c(0xFFFFFF,0.7),0.6)
        draw(box(8.8,3.4,2.4,7.3,1.2),white);draw(box(8.65,12,2.7,2.7,1.35),white)
    } else {
        let p=CGMutablePath()
        p.move(to:P(x:1.4,y:9.5))
        p.addCurve(to:P(x:7.2,y:3.8),control1:P(x:4.7,y:9.5),control2:P(x:5.2,y:3.8))
        p.addCurve(to:P(x:12.2,y:14.2),control1:P(x:10.1,y:3.8),control2:P(x:9,y:14.2))
        p.addCurve(to:P(x:18.6,y:8.1),control1:P(x:14.2,y:14.2),control2:P(x:14.6,y:8.1))
        cg.setLineCap(.round);line(p,white,2.25)
    }
    cg.restoreGState()
}
func panel(_ left:CGFloat,alert:Bool) {
    cg.saveGState()
    cg.translateBy(x:left,y:167)
    let bar=box(0,0,682,64,23)
    draw(bar,c(0xF7FFFF,0.065));line(bar,c(0xFAFFFF,0.15),1.5)
    tray(341,32,alert)
    symbol("wifi",421,32,25)
    symbol("magnifyingglass",480,32,24)
    symbol("switch.2",538,32,25)
    label("23:13",648,32,26,.medium,white,right:true)
    cg.translateBy(x:43,y:74)
    let menu=box(0,0,596,alert ? 493:450,34)
    cg.saveGState()
    cg.setShadow(offset:CGSize(width:0,height:-20),blur:44,color:c(0x00040D,0.46).cgColor)
    draw(menu,c(0x161D2C))
    cg.restoreGState()
    linear(menu,[c(0x313D49),c(0x262F3C),c(0x242C3A)],P(x:0,y:0),P(x:420,y:490))
    line(menu,c(0xFFFFFF,0.25),2)
    picture(alert ? "alert":"normal",6,9,584,200)
    if alert {label("Check pressure in the Memory tab.",42,230,25,.regular,c(0xB1BCC9))}
    let offset:CGFloat=alert ? 43:0
    func row(_ glyph:String,_ string:String,_ y:CGFloat) {
        symbol(glyph,54,y+offset,25,c(0xF0F6FF))
        label(string,93,y+offset,28,.regular)
    }
    row("doc.on.doc","Copy report",237)
    row("waveform.path.ecg","Activity Monitor",287)
    draw(box(30,320+offset,536,2,1),c(0xFFFFFF,0.15))
    row("gearshape","Settings",357)
    symbol("chevron.right",547,357+offset,20)
    row("power","Quit Wisp",408)
    label("⌘Q",556,408+offset,25,.regular,c(0xC3CBD5),right:true)
    cg.restoreGState()
}
panel(92,alert:false)
panel(826,alert:true)
let result=NSBitmapImageRep(cgImage:cg.makeImage()!).representation(using:.png,properties:[:])!
try result.write(to:src.appendingPathComponent("wisp-hero.png"))
