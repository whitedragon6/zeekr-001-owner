import SwiftUI

struct GarageViewer: View {
    @Binding var angle: Int
    @Binding var background: String
    @ObservedObject var store: DriveStore
    @EnvironmentObject private var weather:DuoWeather
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var camera = Camera()
    @GestureState private var live: Camera?
    @State private var hidden = false
    @State private var wheel = false
    private let views = ["前侧", "正侧", "后侧"]
    private var animation: Animation? { reduced ? nil : .easeInOut(duration: 0.24) }

    private struct Camera {
        var zoom: CGFloat = 1
        var offset = CGSize.zero

        func moved(_ size: CGSize, factor: CGFloat, at point: CGPoint, by drag: CGSize) -> Camera {
            let scale = min(5, max(1, zoom * factor))
            let ratio = scale / zoom
            func limit(_ length: CGFloat, _ pan: CGFloat, _ focus: CGFloat, _ delta: CGFloat) -> CGFloat {
                let edge = length * (scale - 1) / 2
                let next = pan * ratio + (focus - length / 2) * (1 - ratio) + delta
                return min(edge, max(-edge, next))
            }
            return Camera(zoom: scale, offset: CGSize(
                width: limit(size.width, offset.width, point.x, drag.width),
                height: limit(size.height, offset.height, point.y, drag.height)))
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { tick in
            gallery(DuoSignals(store:store,now:tick.date),now:tick.date)
        }
    }
    private func gallery(_ signals:DuoSignals,now:Date) -> some View {
        GeometryReader { geo in
            let safe = geo.safeAreaInsets
            let size = CGSize(width: geo.size.width + safe.leading + safe.trailing,
                              height: geo.size.height + safe.top + safe.bottom)
            let place = background=="weather" ? weather.scene(at:now) : GaragePlace.resolved(background, dark: scheme == .dark)
            let stage = GarageStage(angle: angle, place: place, size: size, immersive: true, signals: signals,climate:GarageClimate(background,weather))
            let pose = live ?? camera
            ZStack(alignment: .topLeading) {
                stage.overlay(alignment: .topLeading) {
                    if !hidden && (signals.locked != nil || signals.lockInferred) { stage.lockGlyph.position(stage.handle).allowsHitTesting(false) }
                }.id("\(angle).\(place)").transition(.opacity)
                    .animation(animation,value:place)
                    .scaleEffect(pose.zoom).offset(pose.offset)
                    .frame(width: size.width, height: size.height).clipped()
                    .contentShape(Rectangle())
                    .gesture(explore(size))
                    .onTapGesture(count: 2) { point in
                        focus(point, size, scale: camera.zoom > 1 ? 1 : 2.2, rim: false)
                    }
                    .onTapGesture { withAnimation(animation) { hidden.toggle() } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("车辆鉴赏")
                    .accessibilityValue((views.indices.contains(angle) ? views[angle] : "")+"，"+stage.lockDescription)
                    .accessibilityHint("轻点显示或隐藏工具栏，上下轻扫切换视角")
                    .accessibilityAdjustableAction { change($0 == .increment ? angle + 1 : angle - 1) }
                    .offset(x: -safe.leading, y: -safe.top)
                controls(size, point: stage.frontWheel)
                    .padding(.horizontal, geo.size.width < 350 ? 10 : 16)
                    .padding(.vertical, geo.size.height < 420 ? 6 : 14)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .onChange(of: size) { _, _ in camera = Camera(); wheel = false }
        }
        .statusBarHidden()
        .accessibilityAction(.escape) { dismiss() }
    }

    private func explore(_ size: CGSize) -> some Gesture {
        func moved(_ pinch: MagnifyGesture.Value?, _ pan: DragGesture.Value?) -> Camera {
            let anchor = pinch?.startAnchor ?? .center
            let point = CGPoint(x: anchor.x * size.width, y: anchor.y * size.height)
            return camera.moved(size, factor: pinch?.magnification ?? 1, at: point, by: pan?.translation ?? .zero)
        }
        return MagnifyGesture().simultaneously(with: DragGesture(minimumDistance: 10))
            .updating($live) { value, pose, _ in pose = moved(value.first, value.second) }
            .onEnded { value in
                if camera.zoom == 1, value.first == nil, let drag = value.second?.translation,
                   abs(drag.width) > max(32, size.width * 0.07), abs(drag.width) > abs(drag.height) {
                    change(angle + (drag.width < 0 ? 1 : -1))
                } else {
                    camera = moved(value.first, value.second)
                    wheel = false
                }
            }
    }

    private func focus(_ point: CGPoint, _ size: CGSize, scale: CGFloat, rim: Bool) {
        let shift = CGSize(width: size.width / 2 - point.x, height: size.height / 2 - point.y)
        withAnimation(animation) {
            camera = Camera().moved(size, factor: scale, at: point, by: shift)
            wheel = rim
        }
    }

    private func change(_ index: Int) {
        withAnimation(animation) {
            camera = Camera()
            wheel = false
            angle = (index + views.count) % views.count
        }
    }

    private func controls(_ size: CGSize, point: CGPoint) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 46, height: 46) }
                    .viewerGlass().accessibilityLabel("关闭鉴赏").accessibilityIdentifier("viewer.close")
                Spacer()
                if !hidden {
                    Menu {
                        Picker("场景", selection: $background.animation(animation)) {
                            ForEach(GaragePlace.choices, id: \.self) { key in Text(GaragePlace.name(key)).tag(key) }
                        }
                    } label: {
                        Label(GaragePlace.name(background), systemImage: "photo.on.rectangle")
                            .padding(.horizontal, 16).frame(height: 46)
                    }.viewerGlass().accessibilityIdentifier("viewer.scene")
                }
            }
            Spacer(minLength: 0)
            if !hidden {
                HStack(spacing: 10) {
                    HStack(spacing: 0) {
                        ForEach(views.indices, id: \.self) { index in
                            Button { change(index) } label: {
                                Text(views[index]).frame(width: 53, height: 44)
                                    .foregroundStyle(angle == index ? Color.white : Color.primary)
                                    .background(angle == index ? Color.blue : .clear, in: Capsule())
                            }.accessibilityIdentifier("viewer.angle.\(index)")
                                .accessibilityAddTraits(angle == index ? .isSelected : [])
                        }
                    }.padding(4).viewerGlass()
                    Button {
                        focus(point, size, scale: wheel ? 1 : min(4, max(2.2, 4 * size.height / max(size.width, 1))), rim: !wheel)
                    } label: {
                        Label(wheel ? "复位" : "轮毂", systemImage: wheel ? "arrow.uturn.backward" : "scope")
                            .padding(.horizontal, 14).frame(height: 52)
                    }.viewerGlass().accessibilityIdentifier("viewer.wheel")
                }
            }
        }.buttonStyle(.plain).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.76)
    }
}

private extension View {
    @ViewBuilder func viewerGlass() -> some View {
        if #available(iOS 26, *) { glassEffect(.regular.interactive(), in: Capsule()) }
        else { background(.regularMaterial, in: Capsule()) }
    }
}
