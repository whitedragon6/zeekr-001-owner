import SwiftUI

enum GaragePlace {
    static let choices=["auto","studio","bund","sakura","pit","coast","aurora","canyon","lake"]
    static func name(_ key:String)->String {
        switch key {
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
        if choices.contains(key),key != "auto" {return key}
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

struct GarageStage:View {
    let angle:Int
    let place:String
    let size:CGSize
    let immersive:Bool
    var framing=0
    private var w:CGFloat {max(1,size.width)}
    private var h:CGFloat {max(1,size.height)}
    private var side:Bool {angle==1}
    private var rear:Bool {angle==2}
    private var layerWidth:CGFloat {
        let fit=min(w*(side ? 0.95:(w<500 ? 0.94:0.88)),immersive ? h*1.54:max(200,h-172)*2.42)
        if immersive {return fit}
        let sceneScale=GaragePlace.scale(place)
        let lens:CGFloat=framing==1 ? 0.82 : (framing==2 ? 1/sceneScale:1)
        return fit*sceneScale*lens
    }
    private var layerHeight:CGFloat {layerWidth*(side ? 836/1881:rear ? 0.5:2/3)}
    private var floorY:CGFloat {
        guard immersive else {return h-61}
        // In tall windows the pavement can start well below the centre of the photo.
        let margin:CGFloat = place=="lake" ? 0.827 : place=="studio" ? 0.76:0.729
        return max(h*margin,min(h*0.81,h*0.5+layerWidth*0.24))
    }
    private var tyreBase:CGFloat {side ? 0.903:rear ? 0.921:0.821}
    private var origin:CGPoint {
        CGPoint(x:(w-layerWidth)/2,y:floorY-layerHeight*tyreBase)
    }
    private func at(_ x:CGFloat,_ y:CGFloat)->CGPoint {
        CGPoint(x:origin.x+x*layerWidth,y:origin.y+y*layerHeight)
    }
    var frontWheel:CGPoint {side ? at(0.200,0.714):rear ? at(0.083,0.680):at(0.548,0.656)}
    var backWheel:CGPoint {side ? at(0.824,0.715):rear ? at(0.492,0.715):at(0.925,0.615)}
    var cabin:CGPoint {side ? at(0.51,0.34):rear ? at(0.40,0.34):at(0.55,0.34)}
    private var night:Bool {GaragePlace.isNight(place)}
    private var pose:String {side ? "side" : rear ? "rear":"front"}
    // All finishes use the original warm white paint. Only the glazing catches the scene.
    private var art:String {pose+"-layer"}
    private var bodyRect:CGRect {CGRect(origin:origin,size:CGSize(width:layerWidth,height:layerHeight))}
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
    var skyInset:CGFloat {immersive || w>h*1.65 ? 0:96}
    private var reflection:Double {
        switch place {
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
        let bleed:CGFloat=immersive ? 0:100
        let land=max((w+bleed)*2/3,h+skyInset)
        let horizon:CGFloat=place=="lake" ? 0.92 : place=="studio" ? 0.69:0.58
        ZStack(alignment:.topLeading){
            GaragePlace.asset(place).resizable().scaledToFill().frame(width:w+bleed,height:land)
                .clipped().offset(y:(h+skyInset-land)*horizon)
            if !immersive {
                LinearGradient(stops:[.init(color:night ? Color.black.opacity(0.28):Color.white.opacity(0.54),location:0),
                                      .init(color:night ? Color.black.opacity(0.23):Color.white.opacity(0.44),location:0.61),
                                      .init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom)
                    .frame(width:w+bleed,height:min(h*0.52,186)+skyInset)
            }
            ground
            GaragePlace.asset(art).resizable().interpolation(.high)
                .frame(width:bodyRect.width,height:bodyRect.height)
                .overlay {
                    if glass != art {glazing.blendMode(.sourceAtop)}
                }
                .compositingGroup()
                .colorMultiply(Color(white:night ? 0.91:1))
                .position(x:bodyRect.midX,y:skyInset+bodyRect.midY)
        }.frame(width:w+bleed,height:h+skyInset,alignment:.topLeading).clipped().accessibilityHidden(true)
    }
}

struct GaragePicker:View {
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

struct GarageHero:View {
    @ObservedObject var store:DriveStore
    @Binding var background:String
    let width:CGFloat
    let height:CGFloat
    let appearance:()->Void
    let sync:()->Void
    let inspect:()->Void
    @AppStorage("garage.pose") private var position=0
    @AppStorage("garage.framing") private var framing=0
    @State private var viewer=false
    @State private var annotated=false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var angle:Int {(0...2).contains(position) ? position:0}
    private var custom:Bool {store.photo != nil && (background=="photo" || background=="")}
    private var dark:Bool {custom || GaragePlace.isNight(GaragePlace.resolved(background,dark:scheme == .dark))}
    private var ink:Color {dark ? .white:Color(red:0.055,green:0.105,blue:0.18)}
    private var hero:CGFloat {max(330,min(width*0.43+178,max(350,height*0.71)))}
    private var inset:CGFloat {width<370 ? 12:width<530 ? 17:24}
    private var animation:Animation? {reduce ? nil:.easeInOut(duration:0.25)}

    var body:some View {
        scene(GarageStage(angle:angle,place:GaragePlace.resolved(background,dark:scheme == .dark),size:CGSize(width:width,height:hero),immersive:false,framing:framing))
    }
    private func scene(_ stage:GarageStage)->some View {
        ZStack(alignment:.topLeading) {
            Group {
                if custom,let photo=store.photo {
                    Image(uiImage:photo).resizable().scaledToFill().frame(width:width,height:hero).clipped()
                        .overlay(LinearGradient(colors:[.black.opacity(0.65),.clear],startPoint:.top,endPoint:.bottom))
                } else {
                    stage.id(angle).transition(.opacity)
                }
            }.frame(width:width+(custom ? 0:100),height:hero+(custom ? 0:stage.skyInset),alignment:.leading)
             .mask(LinearGradient(stops:[.init(color:.black,location:0.0),.init(color:.black,location:0.86),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
             .offset(y:custom ? 0 : -stage.skyInset)
            Color.clear.frame(width:width,height:hero-125).contentShape(Rectangle())
                .onTapGesture {tapCar()}
                .accessibilityElement().accessibilityAddTraits(.isButton)
                .accessibilityAction {tapCar()}
                .accessibilityValue(["前侧","正侧","后侧"][angle])
                .accessibilityLabel(!store.isDemo ? "车况中心" : annotated ? "收起车身标注":"点按车辆查看车况")
                .accessibilityIdentifier("garage.body")
                .simultaneousGesture(DragGesture(minimumDistance:18).onEnded { drag in
                    let x=drag.translation.width
                    if !custom,abs(x)>35,abs(x)>abs(drag.translation.height)*1.35 {move(x<0 ? 1:-1)}
                }).offset(y:60)
            VStack(spacing:5) {
                header
                if !store.isDemo || !annotated || custom {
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
            if !custom && store.isDemo && annotated {pins(stage).transition(.opacity)}
        }.frame(width:width,height:hero,alignment:.topLeading)
        .onChange(of:store.isDemo){_,_ in annotated=false}
        .onChange(of:background){_,_ in annotated=false}
        .fullScreenCover(isPresented:$viewer){GarageViewer(angle:$position,background:$background)}
    }
    private var quickStamp:String {
        guard !store.isDemo else {return "演示 · 连接车辆"}
        if store.phoneNeedsLogin {return "重新登录"}
        guard store.connected else {return store.automatic ? "同步已断开":"连接车辆"}
        if store.syncing {return "读取中"}
        if store.syncError != nil {return "同步异常"}
        guard let at=store.latest?.at else {return "等待上报"}
        let short=at.formatted(.dateTime.hour(.twoDigits(amPM:.omitted)).minute())
        if Calendar.current.isDateInToday(at) {return short+(store.stale ? " · 旧数据":" · 上报")}
        return at.formatted(.dateTime.month(.defaultDigits).day())+" "+short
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
    private func tapCar() {
        if !store.isDemo || custom {inspect()} else {withAnimation(animation){annotated.toggle()}}
    }
    private func move(_ by:Int) {withAnimation(animation){position=(angle+by+3)%3}}
    private var angles:some View {
        HStack(spacing:0) {
            Button{move(-1)}label:{Image(systemName:"chevron.left").frame(width:39,height:42)}
                .accessibilityLabel("上一视角").accessibilityIdentifier("garage.prev")
            Button{if store.isDemo {tapCar()} else {move(1)}}label:{
                VStack(spacing:3){
                    Text(annotated ? "收起标注":["前侧","正侧","后侧"][angle]).font(.caption.weight(.medium))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    HStack(spacing:4){
                        ForEach(0..<3,id:\.self){i in Capsule().fill(i==angle ? Color.accentColor:Color.secondary.opacity(0.34)).frame(width:i==angle ? 12:5,height:4)}
                    }
                }.frame(width:54,height:42)
            }.accessibilityLabel(store.isDemo ? (annotated ? "收起标注":"查看车身标注"):"下一视角").accessibilityIdentifier("garage.labels")
            Button{move(1)}label:{Image(systemName:"chevron.right").frame(width:39,height:42)}
                .accessibilityLabel("下一视角").accessibilityIdentifier("garage.next")
        }.font(.footnote.weight(.semibold)).garageGlass()
    }
    private func pins(_ stage:GarageStage)->some View {
        let size=min(CGFloat(147),(width-26)/3)
        let top:CGFloat=width<500 ? 98:115
        return ZStack(alignment:.topLeading){
                ForEach(0..<3,id:\.self){i in
                    let x=width*(i==0 ? 0.18:i==1 ? 0.5:0.82)
                    let target=i==0 ? stage.frontWheel:i==1 ? stage.cabin:stage.backWheel
                    let label=i==1 ? "座舱温度":(i==0 ? "前轮":"后轮")+" · 左 / 右"
                    Path{p in
                        p.move(to:CGPoint(x:x,y:top+20))
                        p.addLine(to:CGPoint(x:x,y:top+36))
                        p.addLine(to:target)
                    }.stroke(.white.opacity(0.94),lineWidth:1.5).shadow(color:.black.opacity(0.6),radius:2)
                     .allowsHitTesting(false)
                    Circle().fill(.white).frame(width:11,height:11).overlay{Circle().stroke(.blue,lineWidth:3)}
                        .shadow(radius:3).position(target).allowsHitTesting(false)
                    Button(action:inspect){
                        VStack(spacing:3){
                            Text(label).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                            Text(i==1 ? VehicleCenter.cabin:(i==0 ? VehicleCenter.front:VehicleCenter.rear)).font(.system(.footnote,design:.rounded).weight(.semibold))
                        }.lineLimit(1).minimumScaleFactor(0.66).padding(.horizontal,5).frame(width:size,height:49)
                            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:14,style:.continuous))
                    }.buttonStyle(.plain).position(x:x,y:top).accessibilityIdentifier("garage.pin.\(i)")
                }
        }.frame(width:width,height:hero)
    }
}
private extension View {
    @ViewBuilder func garageGlass()->some View {
        if #available(iOS 26,*) {self.glassEffect(.regular.interactive(),in:Capsule())}
        else {background(.regularMaterial,in:Capsule())}
    }
}
