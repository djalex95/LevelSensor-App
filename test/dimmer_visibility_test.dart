import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_connection.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_protocol.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_type.dart';

void main() {
  test('Ausblenden behält Zuordnung und folgt dem Kanalstatus', () {
    final c = DimmerConnection(id: 'test', name: 'Test');
    addTearDown(c.dispose);
    expect(c.visibleChannels, isEmpty);
    for (var ch = 0; ch < 4; ch++) {
      c.configs[ch] = ChannelConfig(
        channel: ch,
        flags: ch < 2 ? 1 : 0,
        lowLight: 500,
        tripMa: 3000,
      );
    }
    expect(c.visibleChannels, [0, 1]);
    c.channels[0] = const ChannelRecord(
      channel: 0,
      flags: 0,
      level: 0,
      last: 500,
      lowLight: 500,
      faults: 0,
      currentMa: 0,
      peakMa: 0,
    );
    c.configs[3] = c.configs[3]!.copyWith(enabled: true);
    expect(c.visibleChannels, [1, 3]);
    expect(const LedDimmerType().camperModules(c).map((m) => m.key), [
      'test/ch2',
      'test/ch4',
    ]);
  });
}
