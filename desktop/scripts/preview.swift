import AppKit
let bundle=Bundle(path:FileManager.default.currentDirectoryPath+"/build/Zapret2Universal.app")!
let img=bundle.image(forResource:"AppIcon")!
var rect=NSRect(x:0,y:0,width:1024,height:1024)
let cg=img.cgImage(forProposedRect:&rect,context:nil,hints:nil)!
print(cg.width)
if cg.width==1024 {try NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"macos/icon/icon-1024.png"))}
