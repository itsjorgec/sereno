// DesignTokens+TableColumns — column widths of the section tables built in the `DevicesTable` pattern (D-102):
// Credentials, the Data overview and the Dashboards list. Min / ideal pairs like `Metrics.DeviceColumns`; the
// system table hands out what is left over to the columns past their ideal width.

import CoreGraphics

public extension DesignTokens.Metrics {
    /// Credentials: Name · Kind · Created · Last used · Referenced by.
    enum CredentialColumns {
        public static let nameMin: CGFloat = 160
        public static let nameIdeal: CGFloat = 260
        public static let kindMin: CGFloat = 96
        public static let kindIdeal: CGFloat = 120
        public static let createdMin: CGFloat = 90
        public static let createdIdeal: CGFloat = 112
        public static let lastUsedMin: CGFloat = 90
        public static let lastUsedIdeal: CGFloat = 112
        public static let referencedByMin: CGFloat = 100
        public static let referencedByIdeal: CGFloat = 132
    }

    /// The Data overview: Name · Rows · Size · Last write · Retention · Created · Written by (mockup 04 `colgroup`).
    enum DataOverviewColumns {
        public static let nameMin: CGFloat = 160
        public static let nameIdeal: CGFloat = 220
        public static let rowsMin: CGFloat = 64
        public static let rowsIdeal: CGFloat = 96
        public static let sizeMin: CGFloat = 64
        public static let sizeIdeal: CGFloat = 96
        public static let lastWriteMin: CGFloat = 100
        public static let lastWriteIdeal: CGFloat = 130
        public static let retentionMin: CGFloat = 90
        public static let retentionIdeal: CGFloat = 110
        public static let createdMin: CGFloat = 100
        public static let createdIdeal: CGFloat = 130
        public static let writtenByMin: CGFloat = 140
        public static let writtenByIdeal: CGFloat = 240
    }

    /// The Dashboards list: Name · Panels · Last updated · Description.
    enum DashboardListColumns {
        public static let nameMin: CGFloat = 160
        public static let nameIdeal: CGFloat = 224
        public static let panelsMin: CGFloat = 64
        public static let panelsIdeal: CGFloat = 84
        public static let updatedMin: CGFloat = 100
        public static let updatedIdeal: CGFloat = 140
        public static let descriptionMin: CGFloat = 160
        public static let descriptionIdeal: CGFloat = 360
    }
}
