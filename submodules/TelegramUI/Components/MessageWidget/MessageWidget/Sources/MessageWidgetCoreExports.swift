// The widget's core and the values it trades live in UIKit-free modules that the runtime extension links too
// (`WidgetRuntimeFramework`); every client of MessageWidget sees them as before.
@_exported import WidgetCoreKit
@_exported import WidgetCoreValues
