/// `llama-server --list-devices` 출력에서 첫 번째 그래픽 처리 장치 이름. 없으면 ''.
String parseGpuName(String output) {
  final parts = output.split('Available devices:');
  if (parts.length < 2) return '';
  for (final line in parts.last.split('\n')) {
    final i = line.indexOf(': ');
    if (i < 0) continue;
    final name = line.substring(i + 2).trim();
    final memory = name.lastIndexOf(' (');
    return name.endsWith(')') && memory > 0 ? name.substring(0, memory) : name;
  }
  return '';
}
