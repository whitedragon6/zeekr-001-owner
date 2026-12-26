import SwiftUI
import Foundation

enum DuoPart:String,Identifiable,CaseIterable {
    case tyres="四轮胎压", windows="车窗", lock="门锁", trunk="尾门", charge="充电", cabin="座舱"
    var id:String {rawValue}
    var symbol:String {
        switch self {
        case .tyres: "tirepressure"
        case .windows: "car.window.left"
        case .lock: "lock"
        case .trunk: "car.side.rear.open"
        case .charge: "bolt.fill"
        case .cabin: "thermometer.medium"
        }
    }
}

enum DuoLayout:Equatable {
    case standard, landscape, desk(CGFloat)
    static func choose(_ size:CGSize, division:CGRect?) -> Self {
        let w=size.width, h=size.height
        if let seam=division, seam.width > w*0.55, seam.width > seam.height,
           seam.midY>=240, h-seam.midY>=205, w>=450 {return .desk(seam.midY)}
        if w>=728 && h>=470 && w>h*1.12 {return .landscape}
        return .standard
    }
    static func inView(_ geo:GeometryProxy) -> Self {
        var region:CGRect?
        if #available(iOS 27.1,*) {
            region=geo.reservedRegions(kind:.division).first(where:{$0.isActive && $0.frame.width > $0.frame.height})?.frame
        }
        return choose(geo.size,division:region)
    }
}

private final class WeatherTransport:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void) {
        completionHandler(nil)
    }
}

@MainActor final class DuoWeather:ObservableObject {
    static let cities:[(String,String,String)]=[
        ("上海","31.23","121.47"),("杭州","30.27","120.16"),("苏州","31.30","120.59"),("南京","32.06","118.80"),
        ("宁波","29.87","121.55"),("无锡","31.49","120.31"),("北京","39.90","116.41"),("广州","23.13","113.26"),
        ("深圳","22.54","114.06"),("成都","30.57","104.07"),("重庆","29.56","106.55"),("武汉","30.59","114.31"),
        ("西安","34.26","108.94"),("合肥","31.82","117.23"),("长沙","28.23","112.94"),("天津","39.12","117.20")
    ]
    private struct Sample:Codable {
        let city:String
        let code:Int
        let day:Bool
        let measured:Date
    }
    private struct Forecast:Decodable {
        struct Conditions:Decodable {let time:Int;let weather_code:Int;let is_day:Int}
        let current:Conditions
    }
    private static let cacheKey="garage.weather.snapshot.v1"
    @Published var city:String {
        didSet {
            guard oldValue != city else {return}
            UserDefaults.standard.set(city,forKey:"garage.weather.city")
            sample=nil;retry=nil
            UserDefaults.standard.removeObject(forKey:Self.cacheKey)
        }
    }
    @Published private var sample:Sample?
    @Published private(set) var retry:Date?
    @Published private(set) var clock=Date()
    init(){
        city=UserDefaults.standard.string(forKey:"garage.weather.city") ?? ""
        if let data=UserDefaults.standard.data(forKey:Self.cacheKey) {
            sample=try? JSONDecoder().decode(Sample.self,from:data)
        }
    }
    private func valid(_ now:Date)->Sample? {
        guard let sample, sample.city==city,
              (0...5400).contains(now.timeIntervalSince(sample.measured)) else {return nil}
        return sample
    }
    var active:Bool {valid(clock) != nil}
    var rain:Bool {valid(clock).map {Self.wet($0.code)} ?? false}
    var snow:Bool {valid(clock).map {Self.snowy($0.code)} ?? false}
    private static func wet(_ code:Int)->Bool {(51...67).contains(code) || (80...82).contains(code) || (95...99).contains(code)}
    private static func snowy(_ code:Int)->Bool {(71...77).contains(code) || (85...86).contains(code)}
    static func scene(hour:Int,code:Int?,day:Bool?) -> String {
        if let code {
            if snowy(code) {return "lake"}
            if wet(code) {return (day ?? (6..<18).contains(hour)) ? "studio":"pit"}
            if code==45 || code==48 {return "lake"}
        }
        if day==false || (day==nil && !(6..<19).contains(hour)) {return "bund"}
        if (16..<20).contains(hour) {return "coast"}
        return hour<10 ? "studio":"sakura"
    }
    func scene(at now:Date)->String {
        let current=valid(now)
        var calendar=Calendar.current
        if current != nil,let zone=TimeZone(identifier:"Asia/Shanghai") {calendar.timeZone=zone}
        return Self.scene(hour:calendar.component(.hour,from:now),code:current?.code,day:current?.day)
    }
    var caption:String {
        if city.isEmpty {return "只按本机时段变化，未联网"}
        if let current=valid(clock) {
            let kind=snow ? "雪" : rain ? "降水" : [45,48].contains(current.code) ? "雾" : current.day ? "日间":"夜间"
            return city+" · "+kind+" · "+current.measured.formatted(date:.omitted,time:.shortened)
        }
        return retry==nil ? "正在读取城市天气":"天气暂不可用，按本机时段显示"
    }
    func update() async {
        let now=Date()
        clock=now
        guard let (name,lat,lon)=Self.cities.first(where:{$0.0==city}),
              retry.map({$0<=now}) ?? true,
              valid(now).map({now.timeIntervalSince($0.measured)>=1800}) ?? true else {return}
        guard let url=URL(string:"https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=weather_code,is_day&timeformat=unixtime") else {return}
        let config=URLSessionConfiguration.ephemeral
        config.httpCookieStorage=nil;config.urlCache=nil;config.urlCredentialStorage=nil
        config.timeoutIntervalForResource=9
        let transport=URLSession(configuration:config,delegate:WeatherTransport(),delegateQueue:nil)
        defer {transport.invalidateAndCancel()}
        do {
            let (bytes,response)=try await transport.data(from:url)
            try Task.checkCancellation()
            guard name==city, (response as? HTTPURLResponse)?.statusCode==200, bytes.count<=32768 else {throw URLError(.badServerResponse)}
            let value=try JSONDecoder().decode(Forecast.self,from:bytes).current
            let at=Date(timeIntervalSince1970:Double(value.time))
            guard (0...5400).contains(Date().timeIntervalSince(at)),(0...99).contains(value.weather_code),
                  [0,1].contains(value.is_day) else {throw URLError(.cannotParseResponse)}
            let result=Sample(city:name,code:value.weather_code,day:value.is_day==1,measured:at)
            UserDefaults.standard.set(try JSONEncoder().encode(result),forKey:Self.cacheKey)
            clock=Date();sample=result;retry=clock.addingTimeInterval(1800)
        } catch {
            if !Task.isCancelled,name==city {retry=Date().addingTimeInterval(600)}
        }
    }
}

struct DuoWeatherSettings:View {
    @EnvironmentObject var weather:DuoWeather
    var body:some View {
        Section {
            Picker("参考城市",selection:$weather.city){
                Text("仅时段 · 离线").tag("")
                ForEach(DuoWeather.cities,id:\.0){entry in Text(entry.0).tag(entry.0)}
            }
            LabeledContent("当前场景",value:GaragePlace.name(weather.scene(at:weather.clock)))
            Text(weather.caption).foregroundStyle(.secondary).font(.footnote)
            Link("天气数据 · Open-Meteo",destination:URL(string:"https://open-meteo.com/")!)
        } header:{Text("随时光与天气")} footer:{
            Text("选城市后，仅在使用此背景时向 Open-Meteo 查询该市中心的天气。不会读取定位、车辆坐标或账号。网络异常时按时段切换，选「仅时段」可停用并清除天气缓存。")
        }
    }
}
