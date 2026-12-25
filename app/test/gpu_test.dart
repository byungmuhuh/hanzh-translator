import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/engines/gpu.dart';

void main() {
  test('GPU 이름 읽기', () {
    expect(
      parseGpuName('load: x\nAvailable devices:\n  Vulkan0: Intel(R) Iris(R) Xe Graphics (8100 MiB, 7000 MiB free)\n'),
      'Intel(R) Iris(R) Xe Graphics',
    );
    expect(parseGpuName('Available devices:\n  (none)\n'), '');
    expect(parseGpuName(''), '');
  });
}
