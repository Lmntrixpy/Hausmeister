import HACore
import HADashboard
import SwiftUI

/// `type: picture` – `image` URL or `image_entity` (image / person entity picture).
struct PictureCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entity = card["image_entity"]?.stringValue
        let state = entity.flatMap { context.entities.state($0) }
        let path = state?.attributes["entity_picture"]?.stringValue ?? card["image"]?.stringValue
        let tap = CardAction.parse(card["tap_action"], fallback: entity == nil ? .none : CardAction(kind: .moreInfo(entity: nil)))
        RemoteImage(path: path, contentMode: .fill)
            .frame(minHeight: 120)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .background(CardSurface.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { context.perform(tap, entity: entity) }
            .accessibilityLabel(card["alt_text"]?.stringValue ?? state?.friendlyName ?? String(localized: "Bild"))
    }
}

/// `type: picture-entity` – camera snapshot (refreshed every 10 s like the frontend) or
/// entity picture, with name / state footer.
struct PictureEntityCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let cameraID = card["camera_image"]?.stringValue
        let camera = cameraID.flatMap { context.entities.state($0) }
        let path = camera?.attributes["entity_picture"]?.stringValue ?? card["image"]?.stringValue ?? state?.attributes["entity_picture"]?.stringValue
        let isCamera = cameraID != nil || HAEntityID.domain(of: entityID) == "camera"
        let unavailable = (camera ?? state)?.isUnavailable ?? true
        let tap = CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))

        ZStack(alignment: .bottom) {
            if unavailable && isCamera {
                VStack(spacing: 6) {
                    Image(systemName: "video.slash").font(.largeTitle)
                    Text("Kamera nicht verfügbar").font(.footnote)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
            } else {
                CardPicture(path: path, cameraID: isCamera ? (cameraID ?? entityID) : nil,
                            live: card["camera_view"]?.stringValue == "live", contentMode: .fill)
                    .frame(minHeight: 160)
            }
            if (card["show_name"]?.boolValue ?? true) || (card["show_state"]?.boolValue ?? true) {
                HStack {
                    if card["show_name"]?.boolValue ?? true {
                        Text(context.name(card["name"], entityID: entityID)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    Spacer()
                    if card["show_state"]?.boolValue ?? true, let state {
                        Text(context.client.displayState(state)).font(.subheadline)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.black.opacity(0.45))
            }
        }
        .background(CardSurface.background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { context.perform(tap, entity: entityID) }
    }
}

/// The picture of a picture card: a camera live stream with `camera_view: live`, otherwise
/// a camera snapshot every 10 s (`camera_view: auto`, the default) or a fixed image.
struct CardPicture: View {
    let path: String?
    let cameraID: String?
    let live: Bool
    var contentMode: ContentMode = .fill

    var body: some View {
        if let cameraID, live {
            CameraLiveView(entityID: cameraID, contentMode: contentMode)
        } else {
            RemoteImage(path: path, refreshInterval: cameraID != nil ? .seconds(10) : nil, contentMode: contentMode)
        }
    }
}
