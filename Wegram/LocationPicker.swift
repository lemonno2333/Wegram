// In-app map for viewing a received location and a picker for sending a chosen point,
// ported from Telegram-iOS's LocationViewController / LocationPickerController.
// Wegram renders the chrome with the WeUI vocabulary used across the app.

import SwiftUI
import MapKit
import CoreLocation

/// Lets `LocationItem` drive `.sheet(item:)` presentations.
extension LocationItem: Identifiable {
    var id: String { "\(latitude),\(longitude),\(title)" }
}

/// Full-screen in-app map for a received location (Telegram's LocationViewController).
struct LocationMapView: View {
    let location: LocationItem
    @Environment(\.dismiss) private var dismiss

    private var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: location.title.isEmpty ? "位置" : location.title)
            Map(initialPosition: .region(MKCoordinateRegion(center: coordinate,
                                                            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))) {
                Marker(location.title.isEmpty ? "位置" : location.title, coordinate: coordinate)
                    .tint(WeColors.green)
            }
            .mapControls { MapCompass(); MapScaleView() }
            VStack(alignment: .leading, spacing: 4) {
                Text(location.title.isEmpty ? "位置" : location.title)
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                if location.isLive {
                    Label("实时位置", systemImage: "location.fill")
                        .font(.system(size: 12)).foregroundStyle(WeColors.green)
                }
                Text(location.address.isEmpty
                     ? String(format: "%.5f, %.5f", location.latitude, location.longitude)
                     : location.address)
                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(WeUIStyle.surface)
            .overlay(alignment: .top) { WeChatSeparator() }
            Button {
                MapSnapshotCache.open(location)
            } label: {
                Text("在 Apple 地图中打开")
            }
            .buttonStyle(WeUIPrimaryButtonStyle())
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(WeUIStyle.surface)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private enum LocationSendMode: String, CaseIterable {
    case point = "发送位置"
    case live = "共享实时位置"
}

/// Map picker for choosing a point to send (Telegram's LocationPickerController).
struct LocationPickerView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    var topicID: Int32? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 39.9087, longitude: 116.3975),
                           span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
    @State private var center = CLLocationCoordinate2D(latitude: 39.9087, longitude: 116.3975)
    @State private var address = ""
    @State private var locating = false
    @State private var geocoding = false
    @State private var mode: LocationSendMode = .point
    @State private var livePeriod = 3600
    @State private var requestingLiveStart = false

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "位置", leadingTitle: "取消")
            modePicker
            ZStack {
                Map(position: $position) {
                    Marker("", coordinate: center).tint(WeColors.green)
                }
                .mapControls { MapCompass() }
                .onMapCameraChange(frequency: .onEnd) { context in
                    center = context.region.center
                    reverseGeocode()
                }
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.red)
                    .background(Circle().fill(.white).padding(3))
                    .offset(y: -15)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 10) {
                addressCard
                if mode == .live {
                    if let active = store.activeLiveLocation {
                        activeShareCard(active)
                    } else {
                        liveDurationPicker
                        liveSharingNote
                    }
                }
                actionRow
            }
            .padding(16)
            .background(WeUIStyle.surface)
            .overlay(alignment: .top) { WeChatSeparator() }
        }
        .onAppear {
            #if DEBUG
            // The synthetic preview session has no real location; skip the permission prompt.
            if PreviewData.isRequested {
                if ProcessInfo.processInfo.arguments.contains("-WegramPreviewLiveMode") { mode = .live }
                return
            }
            #endif
            Task { await locateCurrent() }
        }
    }

    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach(LocationSendMode.allCases, id: \.self) { item in
                Button { mode = item } label: {
                    VStack(spacing: 5) {
                        Text(item.rawValue)
                            .font(.system(size: 15, weight: mode == item ? .semibold : .regular))
                            .foregroundStyle(mode == item ? WeColors.green : WeUIStyle.secondaryText)
                        Capsule()
                            .fill(mode == item ? WeColors.green : Color.clear)
                            .frame(width: 28, height: 3)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == item ? .isSelected : [])
            }
        }
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
    }

    private var addressCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 18)).foregroundStyle(WeColors.green)
            VStack(alignment: .leading, spacing: 2) {
                Text(address.isEmpty ? "选中的位置" : address)
                    .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(2)
                Text(String(format: "%.5f, %.5f", center.latitude, center.longitude))
                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
            Spacer(minLength: 0)
            if geocoding { ProgressView().controlSize(.small) }
        }
    }

    private var liveDurationPicker: some View {
        HStack(spacing: 8) {
            ForEach(TelegramStore.liveLocationPeriods, id: \.self) { period in
                Button { livePeriod = period } label: {
                    Text(livePeriodTitle(period))
                        .font(.system(size: 14, weight: livePeriod == period ? .medium : .regular))
                        .foregroundStyle(livePeriod == period ? WeColors.green : WeUIStyle.primaryText)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background(livePeriod == period ? WeColors.green.opacity(0.10) : WeColors.canvas,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(livePeriod == period ? WeColors.green : Color.clear, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(livePeriod == period ? .isSelected : [])
            }
        }
    }

    private var liveSharingNote: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            Text("开始后对方可在地图上实时查看你的位置，请保持 Wegram 在前台。")
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func activeShareCard(_ session: ActiveLiveLocation) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "location.fill")
                .font(.system(size: 16)).foregroundStyle(WeColors.green)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.chatID == chatID && session.topicID == topicID
                     ? "正在此聊天共享实时位置" : "正在其他聊天共享实时位置")
                    .font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText)
                LiveLocationCountdownText(expiresAt: session.expiresAt)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(WeColors.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                Task { await locateCurrent() }
            } label: {
                Label(locating ? "定位中…" : "当前位置", systemImage: "location.fill")
                    .font(.system(size: 15))
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(WeColors.canvas, in: RoundedRectangle(cornerRadius: 8))
            }
            .disabled(locating || requestingLiveStart || store.startingLiveLocation)

            if mode == .live {
                if store.activeLiveLocation != nil {
                    Button {
                        store.stopLiveLocation()
                        dismiss()
                    } label: {
                        Text(store.stoppingLiveLocation ? "停止中…" : "停止共享")
                            .font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(WeColors.green, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .disabled(store.stoppingLiveLocation)
                } else {
                    Button { startLiveSharing() } label: {
                        Group {
                            if requestingLiveStart || store.startingLiveLocation {
                                ProgressView().tint(.white)
                            } else {
                                Text("开始共享").font(.system(size: 16, weight: .medium))
                            }
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(WeColors.green, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .disabled(requestingLiveStart || store.startingLiveLocation)
                }
            } else {
                Button {
                    store.sendLocation(latitude: center.latitude, longitude: center.longitude,
                                       to: chatID, topicID: topicID)
                    dismiss()
                } label: {
                    Text("发送").font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(WeColors.green, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func livePeriodTitle(_ period: Int) -> String {
        switch period {
        case 900: return "15分钟"
        case 3600: return "1小时"
        case 28800: return "8小时"
        default: return "\(max(1, period / 60))分钟"
        }
    }

    private func startLiveSharing() {
        guard !requestingLiveStart, store.activeLiveLocation == nil else { return }
        requestingLiveStart = true
        Task {
            defer { requestingLiveStart = false }
            #if DEBUG
            if PreviewData.isRequested {
                store.startLiveLocation(latitude: center.latitude, longitude: center.longitude,
                                        period: livePeriod, to: chatID, topicID: topicID)
                dismiss()
                return
            }
            #endif
            let coordinate = await LocationSharing.shared.requestCurrentLocation() ?? center
            store.startLiveLocation(latitude: coordinate.latitude, longitude: coordinate.longitude,
                                    period: livePeriod, to: chatID, topicID: topicID)
            dismiss()
        }
    }

    private func locateCurrent() async {
        locating = true
        defer { locating = false }
        guard let coordinate = await LocationSharing.shared.requestCurrentLocation() else { return }
        center = coordinate
        position = .region(MKCoordinateRegion(center: coordinate,
                                              span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
        reverseGeocode()
    }

    private func reverseGeocode() {
        let coordinate = center
        geocoding = true
        Task {
            defer { geocoding = false }
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first
            guard let placemark else { return }
            let parts = [placemark.name, placemark.locality, placemark.administrativeArea, placemark.country]
                .compactMap { $0 }.filter { !$0.isEmpty }
            var seen = Set<String>()
            let unique = parts.filter { seen.insert($0).inserted }
            address = unique.joined(separator: " ")
        }
    }
}

/// mm:ss (or h:mm:ss) label shared by the bubble, banner and picker.
func formatLiveLocationDuration(_ seconds: Int) -> String {
    let value = max(0, seconds)
    let hours = value / 3600, minutes = (value % 3600) / 60, secs = value % 60
    return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs)
                     : String(format: "%02d:%02d", minutes, secs)
}

/// Ticking countdown for a live-location share; a nil expiry means an indefinite share.
struct LiveLocationCountdownText: View {
    let expiresAt: Date?

    var body: some View {
        if let expiresAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = Int(expiresAt.timeIntervalSince(context.date))
                Text(remaining > 0 ? "剩余 \(formatLiveLocationDuration(remaining))" : "共享已结束")
                    .font(.system(size: 12))
                    .foregroundStyle(WeColors.secondary)
            }
        } else {
            Text("持续共享中")
                .font(.system(size: 12))
                .foregroundStyle(WeColors.secondary)
        }
    }
}

/// The chat's single live-location entry: WeChat's persistent sharing bar.
struct LiveLocationBanner: View {
    let session: ActiveLiveLocation
    let stopping: Bool
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "location.fill")
                .font(.system(size: 14)).foregroundStyle(WeColors.green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("正在共享实时位置")
                    .font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText)
                LiveLocationCountdownText(expiresAt: session.expiresAt)
            }
            Spacer(minLength: 0)
            Button(action: onStop) {
                Text(stopping ? "停止中…" : "停止")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(WeColors.green)
                    .frame(minWidth: 44, minHeight: 32)
            }
            .buttonStyle(.plain)
            .disabled(stopping)
            .accessibilityLabel("停止共享实时位置")
        }
        .padding(.horizontal, 14).frame(minHeight: 48)
        .background(WeColors.bar)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
    }
}
