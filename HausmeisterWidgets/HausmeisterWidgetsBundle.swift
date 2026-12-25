import SwiftUI
import WidgetKit

/// Widgets and Live Activities on iOS 17; widgets plus Control Center controls from iOS 18 (as the official app).
@main
enum WidgetLauncher {
    static func main() {
        if #available(iOS 18.0, *) {
            HausmeisterWidgets18.main()
        } else {
            HausmeisterWidgets17.main()
        }
    }
}

struct HausmeisterWidgets17: WidgetBundle {
    var body: some Widget {
        EntitiesWidget()
        ActionsWidget()
        SensorsWidget()
        DashboardsWidget()
        GaugeWidget()
        DetailsWidget()
        EntityLiveActivity()
    }
}

@available(iOS 18.0, *)
struct HausmeisterWidgets18: WidgetBundle {
    var body: some Widget {
        LightControl()
        SwitchControl()
        FanControl()
        CoverControl()
        RunControl()
        OpenDashboardControl()
        OpenEntityControl()
        OpenAppControl()
        EntitiesWidget()
        ActionsWidget()
        SensorsWidget()
        DashboardsWidget()
        GaugeWidget()
        DetailsWidget()
        EntityLiveActivity()
    }
}
