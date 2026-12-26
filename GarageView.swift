import SwiftUI

enum GaragePlace {
    static let choices=["auto","weather","studio","bund","sakura","pit","coast","aurora","canyon","lake"]
    static func name(_ key:String)->String {
        switch key {
        case "weather":"随时光与天气"
        case "studio":"晨光展厅"
        case "bund":"浦江蓝调"
        case "coast":"落日海岸"
        case "lake":"雪山湖畔"
        case "sakura":"富士花见"
        case "pit":"夜赛维修区"
        case "canyon":"红岩公路"
        case "aurora":"极光峡湾"
        case "photo":"本机照片"
        default:"跟随系统"
        }
    }
    static func resolved(_ key:String,dark:Bool)->String {
        if choices.contains(key),key != "auto",key != "weather" {return key}
        return dark ? "bund":"studio"
    }
    static func asset(_ name:String)->Image {
        Image(uiImage:UIImage(named:"Garage/"+name+".png") ?? UIImage())
    }
    static func isNight(_ key:String)->Bool { ["bund","pit","aurora"].contains(key) }
    static func scale(_ key:String)->CGFloat {
        switch key {
        case "studio":0.90
        case "bund":0.78
        case "sakura":0.80
        case "pit":0.84
        case "coast":0.83
        case "lake":0.81
        case "canyon":0.82
        case "aurora":0.76
        default:0.84
        }
    }
}


struct GarageClimate {
    let precipitation:Bool
    let snow:Bool
    init(rain:Bool=false,snow:Bool=false) {
        precipitation=rain || snow
        self.snow=snow
    }

    @MainActor init(_ key:String,_ weather:DuoWeather) {
        let enabled=key=="weather" && weather.active
        self.init(rain:enabled && weather.rain,snow:enabled && weather.snow)
    }
}

private struct GarageAir:View {
    let snow:Bool
    let pavement:CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase

    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/24.0,paused:reduced || phase != .active)) { tick in
            let time:CGFloat=reduced ? 0:tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:86_400)
            Canvas { context, size in
                let count=min(172,max(27,Int(size.width*size.height/3750)))
                let height=min(size.height,pavement+32)
                for index in 0..<count {
                    let t=CGFloat(index)
                    let depth=CGFloat(1+(index*7)%9)/10
                    let speed=(snow ? 21.0:175.0)*(0.5+depth)
                    let pathLength=max(1,height+14)
                    let y=(t*79+time*speed).truncatingRemainder(dividingBy:pathLength)-7
                    let drift=snow ? sin(time*0.8+t)*11 : -0.13*y
                    let x=(t*179.1+drift+size.width).truncatingRemainder(dividingBy:size.width+10)-5
                    let light=Color.white.opacity(0.18+depth*0.39)
                    if snow {
                        let d=1+depth*2.2
                        context.fill(Path(ellipseIn:CGRect(x:x,y:y,width:d,height:d)),with:.color(light))
                    } else {
                        var streak=Path()
                        streak.move(to:CGPoint(x:x,y:y))
                        streak.addLine(to:CGPoint(x:x-depth*1.8,y:y+depth*14))
                        context.stroke(streak,with:.color(light),lineWidth:0.4+depth*0.6)
                    }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}


struct GarageStage:View {
    let angle:Int
    let place:String
    let size:CGSize
    let immersive:Bool
    struct Layout {
        let center:CGFloat
        let floor:CGFloat
        let width:CGFloat
    }
    let signals:DuoSignals
    var framing=0
    var layout:Layout?=nil
    var climate=GarageClimate()
    private var w:CGFloat {max(1,size.width)}
    private var h:CGFloat {max(1,size.height)}
    private var side:Bool {angle==1}
    private var rear:Bool {angle==2}
    private var layerWidth:CGFloat {
        if let layout {
            let lens:CGFloat=framing==1 ? 0.82:framing==2 ? 1.10:1
            let space=min(layout.center,w-layout.center)-4
            let limit:CGFloat=hatch && rear ? 0.62:hatch ? 0.46:0.42
            return max(1,min(layout.width*lens,space*(hatch && side ? 1.74:1.97),(layout.floor-12)/limit))
        }
        let fit=min(w*(side ? 0.95:(w<500 ? 0.94:0.88)),immersive ? h*1.54:max(200,h-172)*2.42)
        let limit:CGFloat = hatch ? min(w*0.91,max(140,h-(immersive ? 52:192)) / (rear ? 0.59:0.45)):fit
        if immersive {return min(fit,limit)}
        let sceneScale=GaragePlace.scale(place)
        let lens:CGFloat=framing==1 ? 0.82 : (framing==2 ? 1/sceneScale:1)
        return min(fit*sceneScale*lens,limit)
    }
    private var layerHeight:CGFloat {layerWidth*(side ? 836/1881:rear ? 0.5:2/3)}
    private var floorY:CGFloat {
        if let layout {return layout.floor}
        guard immersive else {return h-61}
        // In tall windows the pavement can start well below the centre of the photo.
        let margin:CGFloat = place=="lake" ? 0.827 : place=="studio" ? 0.76:0.729
        return max(h*margin,min(h*0.81,h*0.5+layerWidth*0.24))
    }
    private var tyreBase:CGFloat {side ? 0.903:rear ? 0.921:0.821}
    private var origin:CGPoint {
        CGPoint(x:(layout?.center ?? w/2)-layerWidth/2,y:floorY-layerHeight*tyreBase)
    }
    private func at(_ x:CGFloat,_ y:CGFloat)->CGPoint {
        CGPoint(x:origin.x+x*layerWidth,y:origin.y+y*layerHeight)
    }
    var frontWheel:CGPoint {side ? at(0.200,0.714):rear ? at(0.083,0.680):at(0.548,0.656)}
    var backWheel:CGPoint {side ? at(0.824,0.715):rear ? at(0.492,0.715):at(0.925,0.615)}
    private var night:Bool {GaragePlace.isNight(place)}
    private var pose:String {side ? "side" : rear ? "rear":"front"}
    // All finishes use the original warm white paint. Only the glazing catches the scene.
    private var hatch:Bool {signals.trunkOpen == true}
    private var art:String {hatch ? "hatch-"+pose:pose+"-layer"}
    // Anchor alternate artwork to the same tyre contact patches.
    private var bodyRect:CGRect {
        if hatch && side {
            let width=layerWidth*1.067
            return CGRect(x:frontWheel.x-width*0.185,y:floorY-width*0.5*0.883,width:width,height:width*0.5)
        }
        if hatch && rear {
            let width=layerWidth*1.007
            return CGRect(x:origin.x+layerWidth*0.0055,y:floorY-width*2/3*0.932,width:width,height:width*2/3)
        }
        return CGRect(origin:origin,size:CGSize(width:layerWidth,height:layerHeight))
    }
    private func onBody(_ x:CGFloat,_ y:CGFloat)->CGPoint {
        let box=bodyRect
        return CGPoint(x:box.minX+x*box.width,y:box.minY+y*box.height)
    }
    var handle:CGPoint {
        if side {return hatch ? onBody(0.469,0.519):onBody(0.505,0.464)}
        if rear {return hatch ? onBody(0.27,0.569):onBody(0.278,0.44)}
        return onBody(0.742,0.442)
    }
    private var glass:String {
        if night {return "night-"+pose}
        return (place=="canyon" || place=="coast") ? art:"soft-"+pose
    }
    private var glazing:some View {
        let belt:CGFloat=side ? 0.419:rear ? 0.401:0.387
        return GaragePlace.asset(glass).resizable().interpolation(.high)
            .saturation(night ? 0.53:0.90)
            .mask(LinearGradient(stops:[
                .init(color:.black,location:0),
                .init(color:.black,location:belt-0.024),
                .init(color:.clear,location:belt)
            ],startPoint:.top,endPoint:.bottom))
    }
    var skyInset:CGFloat {layout != nil || immersive || w>h*1.65 ? 0:96}
    private var reflection:Double {
        if climate.precipitation {return climate.snow ? 0.16:0.48}
        return switch place {
        case "pit":0.42
        case "bund":0.32
        case "lake":0.29
        case "studio":0.14
        default:0
        }
    }
    // Offsets from the nearest wheel, measured in fractions of the vehicle layer width.
    private var contacts:[CGPoint] {
        if side {return [CGPoint(x:0.20,y:0),CGPoint(x:0.824,y:0)]}
        if rear {return [CGPoint(x:0.104,y:-0.035),CGPoint(x:0.50,y:0),CGPoint(x:0.842,y:-0.015)]}
        return [CGPoint(x:0.112,y:-0.015),CGPoint(x:0.531,y:0),CGPoint(x:0.91,y:-0.045)]
    }
    private var ground:some View {
        let width=layerWidth
        let baseline=skyInset+floorY
        let points=contacts
        let alpha=reflection
        let pavement=place=="canyon" || place=="coast"
        return Canvas { ctx, _ in
            ctx.translateBy(x:origin.x,y:baseline)
            // Project the reflection around each visible tyre contact line, fading into the road.
            if alpha>0 {
                let resolved=ctx.resolve(GaragePlace.asset(art))
                let compression:CGFloat=place=="studio" ? 0.49:0.72
                var mirror=ctx
                mirror.opacity=alpha
                mirror.addFilter(.blur(radius:width*(place=="pit" ? 0.005:0.008)))
                mirror.drawLayer { layer in
                    for i in 1..<points.count {
                        let a=points[i-1],b=points[i],slope=(b.y-a.y)/(b.x-a.x)
                        let left=i==1 ? 0:a.x, right=i==points.count-1 ? 1:b.x
                        var strip=layer
                        strip.clip(to:Path(CGRect(x:left*width,y:-0.06*width,width:(right-left)*width,height:0.34*width)))
                        strip.concatenate(CGAffineTransform(a:1,b:(1+compression)*slope,c:0,d:-compression,tx:0,
                                                            ty:width*(1+compression)*(a.y-slope*a.x)))
                        strip.draw(resolved,in:bodyRect.offsetBy(dx:-origin.x,dy:-floorY))
                    }
                    layer.blendMode = .destinationIn
                    layer.fill(Path(CGRect(x:0,y:-0.06*width,width:width,height:0.36*width)),
                        with:.linearGradient(Gradient(colors:[.white,.clear]),
                        startPoint:CGPoint(x:0,y:-0.025*width),endPoint:CGPoint(x:0,y:width*0.23)))
                }
            }
            // Broad cast shadow, tighter occlusion under the chassis, then tyre contact patches.
            func penumbra(_ x:CGFloat,_ y:CGFloat,_ dx:CGFloat,_ dy:CGFloat,_ blur:CGFloat,_ opacity:Double) {
                var shadow=ctx
                shadow.addFilter(.blur(radius:blur*width))
                let rect=CGRect(x:(x-dx/2)*width,y:(y-dy/2)*width,width:dx*width,height:dy*width)
                shadow.fill(Path(ellipseIn:rect),with:.color(.black.opacity(opacity)))
            }
            penumbra(pavement ? 0.45:0.5,side ? -0.019:-0.044,1.04,side ? 0.073:0.125,0.031,night ? 0.66:0.38)
            var outline=Path()
            outline.move(to:CGPoint(x:width*0.04,y:-width*0.075))
            for pt in points {outline.addLine(to:CGPoint(x:width*pt.x,y:width*(pt.y-0.004)))}
            outline.addLine(to:CGPoint(x:width*0.96,y:-width*0.075))
            outline.addLine(to:CGPoint(x:width*0.50,y:-width*0.134))
            outline.closeSubpath()
            var occlusion=ctx
            occlusion.addFilter(.blur(radius:width*0.012))
            occlusion.fill(outline,with:.color(.black.opacity(night ? 0.86:0.71)))
            for pt in points {
                penumbra(pt.x,pt.y-0.002,0.152,0.024,0.008,0.76)
                penumbra(pt.x,pt.y-0.001,0.096,0.011,0.0025,0.94)
            }
        }.allowsHitTesting(false)
    }

    var body:some View {
        let bleed:CGFloat=immersive || layout != nil ? 0:100
        let land=max((w+bleed)*2/3,h+skyInset)
        let horizon:CGFloat=place=="lake" ? 0.92 : place=="studio" ? 0.69:0.58
        ZStack(alignment:.topLeading){
            GaragePlace.asset(place).resizable().scaledToFill().frame(width:w+bleed,height:land)
                .clipped().offset(y:(h+skyInset-land)*horizon)
            if climate.precipitation {
                LinearGradient(colors:[.indigo.opacity(0.10), .clear,
                    Color(white:climate.snow ? 1:0.55).opacity(0.13)],startPoint:.top,endPoint:.bottom)
                GarageAir(snow:climate.snow,pavement:floorY+skyInset)
            }
            if !immersive && layout==nil {
                LinearGradient(stops:[.init(color:night ? Color.black.opacity(0.28):Color.white.opacity(0.54),location:0),
                                      .init(color:night ? Color.black.opacity(0.23):Color.white.opacity(0.44),location:0.61),
                                      .init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom)
                    .frame(width:w+bleed,height:min(h*0.52,186)+skyInset)
            }
            ground
            GaragePlace.asset(art).resizable().interpolation(.high)
                .frame(width:bodyRect.width,height:bodyRect.height)
                .overlay {
                    if !hatch && glass != art {glazing.blendMode(.sourceAtop)}
                    if climate.precipitation && !hatch {
                        LinearGradient(colors:[.white.opacity(0.17),.clear,.cyan.opacity(0.08)],startPoint:.topLeading,endPoint:.bottomTrailing)
                            .mask(GaragePlace.asset(art).resizable())
                            .mask(LinearGradient(stops:[.init(color:.white,location:0.33),.init(color:.clear,location:0.40)],startPoint:.top,endPoint:.bottom))
                    }
                    windows
                }
                .compositingGroup()
                .colorMultiply(Color(white:night ? 0.91:1))
                .position(x:bodyRect.midX,y:skyInset+bodyRect.midY)
        }.frame(width:w+bleed,height:h+skyInset,alignment:.topLeading).clipped().accessibilityHidden(true)
    }
}

struct GaragePicker:View {
    @EnvironmentObject private var weather:DuoWeather
    @Binding var selection:String
    let photo:UIImage?
    private var current:String {selection.isEmpty ? (photo==nil ? "auto":"photo"):selection}
    var body:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:3),spacing:15){
            ForEach(GaragePlace.choices+(photo==nil ? []:["photo"]),id:\.self){ key in
                Button {
                    selection=key
                } label:{
                    VStack(alignment:.leading,spacing:6) {
                        Color.clear.aspectRatio(1.56,contentMode:.fit).overlay {
                            GeometryReader { frame in
                                if key=="photo",let photo {
                                    Image(uiImage:photo).resizable().scaledToFill().frame(width:frame.size.width,height:frame.size.height)
                                } else if key=="weather" {
                                    GaragePlace.asset(weather.scene(at:Date())).resizable().scaledToFill()
                                        .frame(width:frame.size.width,height:frame.size.height).clipped()
                                        .overlay(Image(systemName:"cloud.sun.fill").foregroundStyle(.white).shadow(radius:2))
                                } else if key=="auto" {
                                    HStack(spacing:0) {
                                        ForEach(["studio","bund"],id:\.self){ name in
                                            GaragePlace.asset(name).resizable().scaledToFill()
                                                .frame(width:frame.size.width/2,height:frame.size.height).clipped()
                                        }
                                    }
                                } else {
                                    GaragePlace.asset(key).resizable().scaledToFill()
                                        .frame(width:frame.size.width,height:frame.size.height)
                                }
                            }
                        }.clipShape(RoundedRectangle(cornerRadius:13))
                        .overlay {RoundedRectangle(cornerRadius:13).stroke(selectionColor(key),lineWidth:2)}
                        HStack(spacing:5){
                            Text(GaragePlace.name(key)).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.72)
                            Spacer(minLength:0)
                            if current==key {Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.accentColor)}
                        }
                    }
                }.buttonStyle(.plain).accessibilityIdentifier("garage.place."+key)
                    .accessibilityAddTraits(current==key ? .isSelected:[])
            }
        }.padding(.vertical,6)
    }
    private func selectionColor(_ key:String)->Color {current==key ? .accentColor:.clear}
}


struct DuoStage:View {
    @ObservedObject var store:DriveStore
    let background:String
    let size:CGSize
    let centerX:CGFloat
    let floorY:CGFloat
    let carWidth:CGFloat
    let selected:DuoPart?
    let inspect:(DuoPart)->Void
    @AppStorage("garage.pose") private var position=0
    @AppStorage("garage.framing") private var framing=0
    @EnvironmentObject private var weather:DuoWeather
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body:some View {
        if let photo=store.photo,background=="photo" || background.isEmpty {
            Image(uiImage:photo).resizable().scaledToFill().frame(width:size.width,height:size.height)
                .clipped().accessibilityLabel("本机车辆照片")
        } else {
            TimelineView(.periodic(from:.now,by:10)) { tick in
                let angle=(0...2).contains(position) ? position:0
                let scene=background=="weather" ? weather.scene(at:tick.date):GaragePlace.resolved(background,dark:scheme == .dark)
                let stage=GarageStage(angle:angle,place:scene,size:size,immersive:false,
                    signals:DuoSignals(store:store,now:tick.date),framing:framing,
                    layout:.init(center:centerX,floor:floorY,width:carWidth),
                    climate:GarageClimate(background,weather))
                ZStack(alignment:.topLeading) {
                    stage.id("\(angle).\(scene)").transition(.opacity)
                    stage.interaction(selected,inspect:inspect) { step in
                        withAnimation(reduced ? nil:.easeInOut(duration:0.24)){position=(angle+step+3)%3}
                    }
                }.frame(width:size.width,height:size.height,alignment:.topLeading)
                 .animation(reduced ? nil:.easeInOut(duration:0.45),value:scene)
            }
        }
    }
}

struct GarageHero:View {
    @ObservedObject var store:DriveStore
    @Binding var background:String
    let width:CGFloat
    let height:CGFloat
    let appearance:()->Void
    let sync:()->Void
    let inspect:()->Void
    var selected:DuoPart?=nil
    var inspectPart:((DuoPart)->Void)?=nil
    @EnvironmentObject private var weather:DuoWeather
    @AppStorage("garage.pose") private var position=0
    @AppStorage("garage.framing") private var framing=0
    @State private var viewer=false
    @State private var annotated=false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var angle:Int {(0...2).contains(position) ? position:0}
    private var custom:Bool {store.photo != nil && (background=="photo" || background=="")}
    private var dark:Bool {custom || GaragePlace.isNight(resolved(.now))}
    private var ink:Color {dark ? .white:Color(red:0.055,green:0.105,blue:0.18)}
    private var hero:CGFloat {max(330,min(width*0.43+178,max(350,height*0.71)))}
    private var inset:CGFloat {width<370 ? 12:width<530 ? 17:24}
    private var animation:Animation? {reduce ? nil:.easeInOut(duration:0.25)}

    private func resolved(_ date:Date)->String {
        background=="weather" ? weather.scene(at:date):GaragePlace.resolved(background,dark:scheme == .dark)
    }
    private var activePart:DuoPart? {inspectPart==nil ? (annotated ? .tyres:nil):selected}

    var body:some View {
        TimelineView(.periodic(from:.now,by:10)) {tick in
            scene(GarageStage(angle:angle,place:resolved(tick.date),size:CGSize(width:width,height:hero),immersive:false,
                signals:DuoSignals(store:store,now:tick.date),framing:framing,climate:GarageClimate(background,weather)))
        }
    }
    private func scene(_ stage:GarageStage)->some View {
        ZStack(alignment:.topLeading) {
            Group {
                if custom,let photo=store.photo {
                    Image(uiImage:photo).resizable().scaledToFill().frame(width:width,height:hero).clipped()
                        .overlay(LinearGradient(colors:[.black.opacity(0.65),.clear],startPoint:.top,endPoint:.bottom))
                } else {
                    stage.id("\(angle).\(stage.place)").transition(.opacity)
                }
            }.frame(width:width+(custom ? 0:100),height:hero+(custom ? 0:stage.skyInset),alignment:.leading)
             .mask(LinearGradient(stops:[.init(color:.black,location:0.0),.init(color:.black,location:0.86),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
             .offset(y:custom ? 0 : -stage.skyInset)
            if custom {
                Button(action:inspect) {Color.clear.frame(width:width,height:hero-125).contentShape(Rectangle())}
                    .accessibilityLabel("查看车况").offset(y:60)
            } else {
                stage.interaction(activePart,inspect:read,move:move)
            }
            VStack(spacing:5) {
                header
                if activePart != .tyres || custom {
                    summary
                }
                Spacer(minLength:0)
                if !custom && store.vehicle.model != "001" {
                    Text("001 示意图").font(.caption2.weight(.medium))
                        .foregroundStyle(ink).frame(maxWidth:.infinity,alignment:.trailing)
                }
                HStack(spacing:8) {
                    Button(action:appearance){
                        Label("背景",systemImage:"photo.on.rectangle").font(.footnote.weight(.medium)).padding(.horizontal,12).frame(height:42).garageGlass()
                    }.accessibilityIdentifier("garage.background")
                    Spacer(minLength:0)
                    if !custom {angles}
                    Spacer(minLength:0)
                    if custom {
                        Button(action:inspect){Image(systemName:"car.side").frame(width:44,height:44).garageGlass()}
                    } else {
                        Button {annotated=false;viewer=true} label:{
                            Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:17,weight:.medium))
                               .frame(width:44,height:44).garageGlass()
                        }.accessibilityLabel("全屏赏车").accessibilityIdentifier("garage.viewer")
                    }
                }.frame(height:46)
            }.padding(.horizontal,inset).padding(.top,7).padding(.bottom,11)
                .frame(width:width,height:hero).buttonStyle(.plain)
        }.frame(width:width,height:hero,alignment:.topLeading)
        .onChange(of:store.isDemo){_,_ in annotated=false}
        .animation(animation,value:stage.place)
        .onChange(of:background){_,_ in annotated=false}
        .fullScreenCover(isPresented:$viewer){GarageViewer(angle:$position,background:$background,store:store)}
    }
    private var quickStamp:String {
        if store.phoneNeedsLogin {return "重新登录"}
        if store.phoneLinked && !store.connected {return "直连已暂停"}
        guard !store.isDemo else {return "演示 · 连接车辆"}
        guard store.connected else {return store.automatic ? "同步已断开":"连接车辆"}
        if store.syncing {return "读取中"}
        if store.syncError != nil {return "同步异常"}
        guard let at=store.latest?.at else {return "等待上报"}
        let short=at.formatted(.dateTime.hour(.twoDigits(amPM:.omitted)).minute())
        let today=Calendar.current.isDateInToday(at)
        let stamp=today ? short : at.formatted(.dateTime.month(.defaultDigits).day())+" "+short
        if store.phoneLinked && store.phoneUnchanged {return "已查 · "+stamp+" 上报"}
        return stamp+(store.stale ? " · 旧数据":" · 上报")
    }
    private var header:some View {
        HStack(spacing:8){
            Button(action:appearance){
                HStack(spacing:5){
                    Text("车主自制").font(.system(size:13,weight:.semibold)).fixedSize()
                    Text(store.vehicle.model).font(.system(size:16,weight:.semibold,design:.rounded))
                        .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.75)
                    Image(systemName:"chevron.down").font(.system(size:10,weight:.bold))
                }.frame(minHeight:42).foregroundStyle(ink)
            }.accessibilityLabel("爱车封面，"+store.vehicle.model)
            Spacer(minLength:0)
            Button(action:sync) {
                TimelineView(.periodic(from:.now,by:60)) { _ in
                    Label(quickStamp,
                          systemImage:store.isDemo ? "play.circle":(store.latest != nil && store.stale ? "clock.badge.exclamationmark":"internaldrive"))
                    .font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal,10).frame(height:40).garageGlass()
                }
            }.layoutPriority(1)
            .accessibilityHint("查看车辆上报时间和同步详情")
            if !store.isDemo {
                Button {
                    if store.connected && !store.phoneNeedsLogin {Task {await store.refreshOwner()}} else {sync()}
                } label:{
                    Image(systemName:store.connected && !store.phoneNeedsLogin ? "arrow.clockwise":"link").frame(width:40,height:40).garageGlass()
                }.disabled(store.syncing).accessibilityLabel(store.connected && !store.phoneNeedsLogin ? "刷新车况":"连接车辆")
            }
        }
    }
    private var summary:some View {
        let car=store.latest,level=store.latest?.soc ?? 0
        return HStack(alignment:.center,spacing:8){
            HStack(alignment:.firstTextBaseline,spacing:5) {
                Text(car?.range.map{String(Int($0.rounded()))} ?? "—")
                    .font(.system(size:min(66,width*0.15),weight:.medium,design:.rounded)).tracking(-2)
                Text("km").font(.headline)
                Text("表显").font(.caption)
            }
            Spacer(minLength:2)
            VStack(alignment:.trailing,spacing:4){
                HStack(alignment:.firstTextBaseline,spacing:5) {
                    Text("电量").font(.caption.weight(.medium))
                    Text(car.map{String(Int($0.soc.rounded()))+"%"} ?? "—").font(.system(size:26,weight:.semibold,design:.rounded))
                }
                HStack(spacing:2){
                    ForEach(0..<20,id:\.self){v in
                        Capsule().fill(Double(v)*5 < level ? (level<20 ? Color.orange:dark ? Color.mint:Color(red:0,green:0.46,blue:0.33)) : ink.opacity(0.15))
                            .frame(width:3,height:8)
                    }
                }
            }
        }.lineLimit(1).minimumScaleFactor(0.68).foregroundStyle(ink).monospacedDigit()
            .shadow(color:dark ? .black.opacity(0.7):.white.opacity(0.86),radius:4)
    }
    private func read(_ part:DuoPart) {
        if let inspectPart {inspectPart(part)}
        else if part == .tyres {withAnimation(animation){annotated.toggle()}}
        else {inspect()}
    }
    private func move(_ by:Int) {withAnimation(animation){position=(angle+by+3)%3}}
    private var angles:some View {
        HStack(spacing:0) {
            Button{move(-1)}label:{Image(systemName:"chevron.left").frame(width:39,height:42)}
                .accessibilityLabel("上一视角").accessibilityIdentifier("garage.prev")
            Button{read(.tyres)}label:{
                VStack(spacing:3){
                    Text(activePart == .tyres ? "收起胎压":["前侧","正侧","后侧"][angle]).font(.caption.weight(.medium))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    HStack(spacing:4){
                        ForEach(0..<3,id:\.self){i in Capsule().fill(i==angle ? Color.accentColor:Color.secondary.opacity(0.34)).frame(width:i==angle ? 12:5,height:4)}
                    }
                }.frame(width:54,height:42)
            }.accessibilityLabel(activePart == .tyres ? "收起胎压":"查看四轮胎压").accessibilityIdentifier("garage.labels")
            Button{move(1)}label:{Image(systemName:"chevron.right").frame(width:39,height:42)}
                .accessibilityLabel("下一视角").accessibilityIdentifier("garage.next")
        }.font(.footnote.weight(.semibold)).garageGlass()
    }
}

private extension View {
    @ViewBuilder func garageGlass()->some View {
        if #available(iOS 26,*) {self.glassEffect(.regular.interactive(),in:Capsule())}
        else {background(.regularMaterial,in:Capsule())}
    }
}

extension GarageStage {
    var lockDescription:String {
        if signals.lockInferred {return "驻车推测已锁，请核对"}
        if let locked=signals.locked {return locked ? "上次上报已锁":"上次上报未锁"}
        return "门锁状态未确认"
    }

    var lockGlyph:some View {
        let closed=signals.locked == true || signals.lockInferred
        let open=signals.locked == false
        let width=min(16,max(12,layerWidth*(side ? 0.034:0.039)))
        let body=RoundedRectangle(cornerRadius:width*0.20,style:.continuous)
        let rim=LinearGradient(colors:[.white,.white.opacity(0.22),.white.opacity(0.82)],
                               startPoint:.topLeading,endPoint:.bottomTrailing)
        let shackle=Path { path in
            let x=width*(open ? 0.74:0.24)
            path.move(to:CGPoint(x:x,y:width*0.13))
            path.addLine(to:CGPoint(x:x,y:-width*0.16))
            path.addArc(center:CGPoint(x:x+width*0.26,y:-width*0.16),radius:width*0.26,
                        startAngle:.degrees(180),endAngle:.degrees(360),clockwise:false)
            path.addLine(to:CGPoint(x:x+width*0.52,y:open ? -width*0.05:width*0.13))
        }
        return ZStack(alignment:.topLeading) {
            if closed || open {
                shackle.stroke(.black.opacity(0.68),style:StrokeStyle(lineWidth:width*0.19,lineCap:.round,dash:signals.lockInferred ? [2,3]:[]))
                shackle.stroke(rim,style:StrokeStyle(lineWidth:width*0.092,lineCap:.round,dash:signals.lockInferred ? [2,3]:[]))
            }
            Group {
                if #available(iOS 26,*) { Color.clear.glassEffect(.clear,in:body) }
                else { body.fill(.ultraThinMaterial) }
            }
            .overlay(body.fill(LinearGradient(colors:[.white.opacity(0.28),.black.opacity(0.24),.black.opacity(0.40)],
                                              startPoint:.topLeading,endPoint:.bottomTrailing)))
            .overlay(body.strokeBorder(rim,lineWidth:0.85))
            .overlay(body.stroke(.black.opacity(0.37),lineWidth:0.55))
            .overlay {
                Group {
                    if signals.lockInferred {
                        Image(systemName:"clock").font(.system(size:width*0.66,weight:.bold))
                    } else if closed || open {
                        VStack(spacing:-width*0.055) {
                            Circle().frame(width:width*0.20,height:width*0.20)
                            Capsule().frame(width:width*0.10,height:width*0.21)
                        }
                    }
                }.foregroundStyle(.black.opacity(0.82)).shadow(color:.white.opacity(0.8),radius:0.35,y:0.55)
            }
        }
        .frame(width:width,height:width*0.74)
        .opacity(signals.lockInferred ? 0.86 : signals.locked == nil ? 0:1)
        .rotationEffect(.degrees(side ? -1:rear ? -4:-3))
        .shadow(color:.black.opacity(0.36),radius:0.85,y:0.9)
    }

    // Traced on the left flank in each perspective, in 800-wide artwork coordinates.
    // The cut edge indicates a nonzero reading. The feed doesn't establish a percentage.
    private var panes:[[CGPoint]] {
        let xy:[[CGFloat]]
        if side {
            xy=[[295,120,363,79,440,85,425,140,316,144,306,123],
                [453,85,513,85,569,91,600,133,451,139]]
        } else if rear {
            xy=[[182,132,242,85,299,79,259,146,176,151],
                [314,79,340,76,387,80,391,132,282,145]]
        } else {
            xy=[[504,184,514,133,564,138,585,205,571,205,538,174],
                [574,139,642,144,686,201,598,205]]
        }
        return xy.map { points in
            stride(from:0,to:points.count,by:2).map { i in
                var x=points[i],y=points[i+1]
                if hatch && side {x=x*0.937-5;y=y*0.937+51}
                if hatch && rear {x=x*0.994-4;y=y*0.994+128}
                return CGPoint(x:x,y:y)
            }
        }
    }
    @ViewBuilder private var windows:some View {
        if signals.windows.count==4 && signals.windows.contains(true) {
            Canvas { context,size in
                let scale=size.width/800
                context.scaleBy(x:scale,y:scale)
                for (index,points) in panes.enumerated() where signals.windows[index*2]==true {
                    var path=Path()
                    path.move(to:points[0])
                    path.addQuadCurve(to:points[2],control:points[1])
                    for point in points.dropFirst(3) {path.addLine(to:point)}
                    path.closeSubpath()
                    var pane=context
                    pane.clip(to:path)
                    let box=path.boundingRect
                    let y=box.maxY-box.height*0.31
                    let cut=CGPoint(x:box.midX,y:y)
                    let sky=CGPoint(x:box.midX,y:box.minY)
                    var cabin=pane
                    cabin.clip(to:Path(CGRect(x:box.minX,y:box.minY,width:box.width,height:y-box.minY)))
                    cabin.fill(path,with:.linearGradient(Gradient(colors:[.black,Color(white:0.20)]),startPoint:sky,endPoint:cut))
                    let u=box.height
                    let x=box.midX+box.width*0.12
                    var seat=Path()
                    seat.move(to:CGPoint(x:x-u*0.21,y:y+3))
                    seat.addQuadCurve(to:CGPoint(x:x-u*0.12,y:y-u*0.38),control:CGPoint(x:x-u*0.15,y:y-u*0.35))
                    seat.addQuadCurve(to:CGPoint(x:x+u*0.18,y:y-u*0.37),control:CGPoint(x:x+u*0.03,y:y-u*0.45))
                    seat.addLine(to:CGPoint(x:x+u*0.27,y:y+3))
                    let light=CGPoint(x:x-u*0.16,y:y-u*0.42)
                    cabin.fill(seat,with:.linearGradient(Gradient(colors:[Color(white:0.49),Color(white:0.21),Color(white:0.11)]),
                                                          startPoint:light,endPoint:CGPoint(x:x+u*0.25,y:y)))
                    cabin.stroke(seat,with:.color(.white.opacity(0.22)),lineWidth:0.7)
                    var rim=Path()
                    rim.move(to:CGPoint(x:box.minX,y:y))
                    rim.addLine(to:CGPoint(x:box.maxX,y:y-1))
                    pane.stroke(rim,with:.color(.black.opacity(0.62)),lineWidth:max(3,2.7/scale))
                    pane.stroke(rim,with:.linearGradient(Gradient(colors:[.orange,Color(red:1,green:0.78,blue:0.39),.orange]),
                               startPoint:CGPoint(x:box.minX,y:y),endPoint:CGPoint(x:box.maxX,y:y)),lineWidth:max(1.7,1.5/scale))
                }
                // A top-down car shows both sides if a far-side pane is out of view.
                if signals.windows[1]==true || signals.windows[3]==true {
                    let x:CGFloat=rear ? 345:side ? 408:522
                    let y:CGFloat=rear ? (hatch ? 170:40):side ? (hatch ? 93:46):93
                    context.translateBy(x:x,y:y)
                    context.scaleBy(x:1/scale,y:1/scale)
                    context.fill(Path(roundedRect:CGRect(x:-19,y:-10,width:38,height:20),cornerRadius:8),with:.color(.black.opacity(0.8)))
                    context.stroke(Path(roundedRect:CGRect(x:-15,y:-4,width:6,height:8),cornerRadius:2),with:.color(.white.opacity(0.75)),lineWidth:1)
                    for i in 0..<4 {
                        let pane=CGRect(x:i<2 ? -7:4,y:i%2==0 ? 3:-6,width:9,height:3)
                        context.fill(Path(roundedRect:pane,cornerRadius:1),with:.color(signals.windows[i]==true ? .orange:.gray))
                    }
                }
            }
        }
    }
}

extension GarageStage {
    private var socket:CGPoint {side ? at(0.282,0.507):rear ? at(0.126,0.483):at(0.607,0.476)}
    private var tail:CGPoint {
        if hatch {return side ? onBody(0.882,0.215):rear ? onBody(0.798,0.13):at(0.958,0.34)}
        return side ? at(0.942,0.430):rear ? at(0.803,0.419):at(0.952,0.425)
    }
    private var glassSpot:CGPoint {side ? at(0.663,0.308):rear ? at(0.421,0.264):at(0.803,0.315)}
    private var seat:CGPoint {side ? at(0.448,0.318):rear ? at(0.263,0.292):at(0.484,0.332)}
    private var backHandle:CGPoint {side ? at(0.728,0.455):rear ? at(0.425,0.423):at(0.870,0.431)}

    // All taps are resolved in vehicle coordinates. No control action is exposed here.
    private func hit(_ point:CGPoint)->DuoPart? {
        let spots:[(DuoPart,CGPoint)]=[
            (.lock,handle),(.lock,backHandle),(.charge,socket),(.trunk,tail),
            (.cabin,seat),(.windows,glassSpot)
        ]
        var best:DuoPart?
        var distance=max(23,layerWidth*0.066)
        for (part,center) in spots {
            let delta=hypot(point.x-center.x,point.y-center.y)
            if delta<distance {best=part;distance=delta}
        }
        let wheelDistance=min(hypot(frontWheel.x-point.x,frontWheel.y-point.y),hypot(backWheel.x-point.x,backWheel.y-point.y))
        if wheelDistance<=max(22,layerWidth*0.089) && (best==nil || wheelDistance<distance) {return .tyres}
        if let best {return best}
        if (rear && point.x>at(0.70,0).x) || point.x>at(0.92,0).x {return .trunk}
        if point.y<handle.y-layerWidth*0.028 {
            if point.x>at(rear ? 0.18:side ? 0.34:0.61,0).x && point.x<at(rear ? 0.54:0.89,0).x {return .windows}
        }
        return nil
    }

    private func pressure(_ offset:Int)->String {
        [offset,offset+1].map { index -> String in
            guard signals.tyres.indices.contains(index),let kpa=signals.tyres[index],
                  kpa.isFinite,(100...500).contains(kpa) else {return "—"}
            return String(Int(kpa.rounded()))
        }.joined(separator:" / ")
    }
    private func wheelPins(_ inspect:@escaping (DuoPart)->Void)->some View {
        let space=layout == nil ? w:layerWidth
        let width=min(149,max(82,space*0.46))
        let center=origin.x+layerWidth/2
        let top=max(layout == nil ? 92:32, floorY-layerWidth*(hatch && rear ? 0.655:0.475)-24)
        return ForEach([0,2],id:\.self){i in
            let pt=i==0 ? frontWheel:backWheel
            let desired=pt.x
            let left=max(width/2+6,layout == nil ? width/2+6 : origin.x+width/2)
            let right=min(w-width/2-6,layout == nil ? w-width/2-6 : origin.x+layerWidth-width/2)
            let midPad=width/2+3
            let x=i==0 ? max(left,min(center-midPad,desired)):min(right,max(center+midPad,desired))
            let heading=i==0 ? "前轮":"后轮"
            Path { line in
                line.move(to:CGPoint(x:x,y:top+21))
                line.addLine(to:pt)
            }.stroke(.white.opacity(0.83),lineWidth:1).shadow(color:.black.opacity(0.55),radius:2)
                .allowsHitTesting(false)
            Circle().fill(.white).frame(width:11,height:11)
                .overlay(Circle().stroke(.mint,lineWidth:1.8)).shadow(color:.black.opacity(0.5),radius:2)
                .position(pt).allowsHitTesting(false)
            Button {inspect(.tyres)} label:{
                VStack(spacing:1) {
                    Text(heading+" · 左 / 右").font(.caption2)
                    Text(pressure(i)+" kPa").font(.system(.footnote,design:.rounded).weight(.semibold))
                }.lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal,6)
                 .frame(width:width,height:44).garageGlass()
            }.buttonStyle(.plain).position(x:x,y:top)
                .accessibilityLabel(heading+"胎压，左、右，"+pressure(i)+" 千帕。收起胎压")
                .accessibilityIdentifier("garage.pin.\(i)")
        }
    }

    func interaction(_ selected:DuoPart?,inspect:@escaping (DuoPart)->Void,move:@escaping (Int)->Void)->some View {
        let top=max(0,bodyRect.minY+bodyRect.height*(hatch ? 0.06:rear ? 0.12:0.17)-8)
        let rect=CGRect(x:max(0,bodyRect.minX-4),y:top,width:bodyRect.width+8,height:max(44,floorY-top+6))
        return ZStack(alignment:.topLeading) {
            Color.clear.frame(width:rect.width,height:rect.height).contentShape(Rectangle())
                .onTapGesture { local in
                    if let part=hit(CGPoint(x:local.x+rect.minX,y:local.y+rect.minY)) {
                        inspect(part)
                    } else { move(1) }
                }
                .simultaneousGesture(DragGesture(minimumDistance:18).onEnded { drag in
                    let x=drag.translation.width
                    if abs(x)>35 && abs(x)>abs(drag.translation.height)*1.35 {move(x<0 ? 1:-1)}
                })
                .accessibilityElement(children:.ignore).accessibilityAddTraits(.isButton)
                .accessibilityLabel("车辆，"+["前侧","正侧","后侧"][angle])
                .accessibilityValue(lockDescription)
                .accessibilityHint("点按切换角度，使用操作菜单查看各部位状态")
                .accessibilityAction {move(1)}
                .accessibilityAction(named:"查看轮胎"){inspect(.tyres)}
                .accessibilityAction(named:"查看车窗"){inspect(.windows)}
                .accessibilityAction(named:"查看车锁"){inspect(.lock)}
                .accessibilityAction(named:"查看尾门"){inspect(.trunk)}
                .accessibilityAction(named:"查看充电口"){inspect(.charge)}
                .accessibilityAction(named:"查看座舱"){inspect(.cabin)}
                .accessibilityIdentifier("garage.body")
                .position(x:rect.midX,y:rect.midY)
            if signals.locked != nil || signals.lockInferred {
                lockGlyph.position(handle).allowsHitTesting(false).accessibilityHidden(true)
            }
            if signals.plugged==true || signals.isCharging {
                Image(systemName:"bolt.fill").font(.system(size:11,weight:.bold))
                    .foregroundStyle(signals.isCharging ? .mint:.white)
                    .padding(4).background(.black.opacity(0.6),in:Circle())
                    .position(socket).allowsHitTesting(false).accessibilityHidden(true)
            }
            if selected == .tyres {wheelPins(inspect)}
        }.frame(width:w,height:h,alignment:.topLeading)
    }
}
