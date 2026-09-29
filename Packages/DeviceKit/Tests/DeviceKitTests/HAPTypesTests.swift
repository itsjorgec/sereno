import DeviceKit
import Testing

@Suite("HAPService.capabilities(forService:)")
struct HAPTypesTests {
    @Test func mapsEachKnownService() {
        #expect(HAPService.capabilities(forService: HAPService.motion) == [.motion, .battery])
        #expect(HAPService.capabilities(forService: HAPService.light) == [.onOff, .brightness, .colorTemperature])
        #expect(HAPService.capabilities(forService: HAPService.lock) == [.lock, .battery])
        #expect(HAPService.capabilities(forService: HAPService.contact) == [.contact, .battery])
        #expect(HAPService.capabilities(forService: HAPService.temperature) == [.temperature, .humidity, .battery])
        #expect(
            HAPService.capabilities(forService: HAPService.airQuality) ==
                [.airQuality, .co2, .temperature, .humidity]
        )
        #expect(
            HAPService.capabilities(forService: HAPService.garageDoor) ==
                [.targetPosition, .currentPosition, .contact]
        )
        #expect(HAPService.capabilities(forService: HAPService.leak) == [.leak, .battery])
        #expect(HAPService.capabilities(forService: HAPService.outlet) == [.onOff, .powerState])
        #expect(HAPService.capabilities(forService: HAPService.humidifier) == [.onOff, .humidity])
        #expect(HAPService.capabilities(forService: HAPService.occupancy) == [.occupancy])
    }

    @Test func unknownServiceMapsToEmpty() {
        #expect(HAPService.capabilities(forService: "not-a-real-service") == [])
    }
}
