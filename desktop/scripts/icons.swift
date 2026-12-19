import AppKit
let root = URL(fileURLWithPath: "macos/icon",isDirectory:true)
func save(_ name:String,_ box:Int,_ content:String) throws -> NSImage {
    let source = """
    <svg xmlns="http://www.w3.org/2000/svg" width="\(box)" height="\(box)" viewBox="0 0 \(box) \(box)">\(content)</svg>
    """
    let data = Data(source.utf8)
    try data.write(to:root.appendingPathComponent("Symbols/\(name).svg"))
    guard let img = NSImage(data:data) else {fatalError(name)}
    return img
}
for state in ["idle","active","scan"] {
    let badge = state == "idle" ? "<circle cx='17.5' cy='17' r='3' stroke='black' stroke-width='1.8' fill='none'/>" : state == "scan" ? "<path d='M18 11 L19.7 15.3 24 17 19.7 18.7 18 23 16.3 18.7 12 17 16.3 15.3Z'/>" : "<circle cx='17.5' cy='17' r='4'/>"
    _ = try save(state,24,"<path d='M1 7L2 4Q2.4 3 4 3H19Q23 3 20.5 6L8 17H13L11.5 21H3Q-1 21 2 17.5L14 7Z'/>"+badge)
}
let ids = try String(contentsOfFile:"build/strategies/strategies.tsv",encoding:.utf8).split(separator:"\n").map {String($0.split(separator:"\t")[0])}
let paths = [
"M6 9h20M6 16h20M6 23h20",
"M6 10l10 12 10-12M10 7l6 7 6-7",
"M6 22l10-13 10 13M12 22l4-5 4 5",
"M6 8l8 8-8 8M18 8l8 8-8 8",
"M6 24V15M13 24V7M20 24V12M26 24V9",
"M6 16h5l4-9 4 18 3-9h5",
"M6 22l7-7 5 4 8-11M18 8h8v8",
"M6 12l10-6 10 6-10 6zM6 19l10 6 10-6",
"M6 7l8 9-8 9M17 23h9",
"M6 20l5-12 5 16 5-16 5 12",
"M6 10h14M6 16h20M6 22h10",
"M7 8h7v7H7zM18 17h7v7h-7zM20 9h4M8 22h4",
"M6 23l8-14 5 9 4-6 4 11z",
"M6 8h6l8 16h6M6 24h6M20 8h6",
"M6 16l10-10 10 10-10 10zM13 16h6",
"M12 6h8M14 6v8L7 25h18l-7-11V6M12 19h8"]
for (i,id) in (ids + ["auto"]).enumerated() {
    var path = paths[min(i,15)]
    var color = i == 0 ? "#65e6bc" : i == 15 ? "#fdbd75" : "#8acbff"
    if i >= 16 {
        color = i < 21 ? "#c4a4ff" : "#ff9caa"
        path = i < 21 ? "M16 5l10 4v7q0 7-10 11Q6 23 6 16V9z" : "M6 12h20v9H6zM10 8h12M10 25h12"
        path += ["M13 15l3 3 4-5","M13 16h6","M16 12v8M12 16h8","M13 13l6 6M13 19l6-6","M13 18l3-6 3 6"][i < 21 ? i-16 : min(4,i-20)]
    }
    if id == "auto" {color="#6dead0"; path="M14 5Q15 16 24 18Q15 19 14 28Q12 19 4 18Q12 16 14 5ZM24 4v7M20.5 7.5h7"}
    _ = try save(id,32,"<rect x='1' y='1' width='30' height='30' rx='8' fill='\(color)' opacity='.14'/><path d='\(path)' fill='none' stroke='\(color)' stroke-width='2.3' stroke-linecap='round' stroke-linejoin='round'/>")
}
