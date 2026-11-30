import '../task_model.dart';

final _exerciseAction = RegExp(
  r'^\s*(?:go\s+for\s+(?:a\s+)?(?:run|jog)|(?:do|start|finish)\s+(?:my\s+|the\s+)?(?:workout|gym session)|go\s+to\s+(?:the\s+)?gym)(?:\s|[.!]|$)',
  caseSensitive: false,
);
final _schoolTask = RegExp(
  r'\b(?:homework|coursework)\b|^\s*(?:revise|study)\s+for\s+(?:the\s+|my\s+)?(?:exam|test)',
  caseSensitive: false,
);
final _workTask = RegExp(
  r'^\s*(?:find\s+(?:new\s+)?(?:website|client)\s+leads|(?:make|draft|finish|write)\s+(?:a\s+|the\s+|my\s+)?(?:social\s+media|content)\s+plan)(?:\s|[.!]|$)',
  caseSensitive: false,
);
final _clientTask = RegExp(
  r'^\s*(?:(?:send|draft|review|pay)\s+(?:a|the|my|our)\s+(?:client|customer)(?:[’\x27]s)?\s+(?:invoice|proposal|contract)'
  r'|follow\s+up\s+with\s+(?:a|the|my|our)\s+(?:[\w-]+\s+){0,3}(?:client|customer)\s+(?:about|on)\s+(?:a|the|their)\s+(?:invoice|proposal|contract))\b',
  caseSensitive: false,
);
final _studyMaterials = RegExp(
  r'^\s*(?:read|review|print|summari[sz]e)\s+(?:my|the)\s+(?:lecture\s+notes|revision\s+sheets\s+for\s+my\s+(?:[\w-]+\s+){0,3}exam)\b',
  caseSensitive: false,
);
final _trainingGear = RegExp(
  r'^\s*(?:find|pack|bring|replace|buy)\s+(?:a|my|the)\s+(?:lifting\s+belt|knee\s+sleeves|wrist\s+wraps|gym\s+shoes)\b'
  r'[^.!?\r\n]{0,80}\b(?:for|to)\s+(?:the|my)\s+(?:gym|workout)\b',
  caseSensitive: false,
);
final _healthTask = RegExp(
  r'^\s*(?:(?:call|ask|email)\s+(?:my\s+(?:dentist|orthodontist|doctor|optometrist)|the\s+(?:dentist|orthodontist|doctor|optometrist)\s+about\s+my)'
  r'|(?:refill|collect|pick\s+up|renew)\s+my\s+prescription'
  r'|(?:weigh|log|record)\s+(?:my|the)\s+[^.!?\r\n]{1,65}\s+for\s+my\s+(?:nutrition|food)\s+log)\b',
  caseSensitive: false,
);
const _familyMember =
    r'sister|brother|son|daughter|mum|mom|dad|parent|cousin|partner|child|kid';
final _familyOccasion = RegExp(
  r'^\s*(?:buy|pick\s+up|get|make|send)\s+(?:an?|the)\s+(?:birthday|anniversary)\s+(?:card|gift)\s+for\s+my\s+'
  '(?:$_familyMember)\\b',
  caseSensitive: false,
);

/// High-signal defaults for a title. Manual category choices take precedence.
String? taskCategoryHint(String title, Iterable<String> allowed) {
  if (_familyAppointment.hasMatch(title)) {
    return allowed.contains('personal') ? 'personal' : null;
  }
  final matches = [
    if (_exerciseAction.hasMatch(title) || _trainingGear.hasMatch(title)) 'gym',
    if (_schoolTask.hasMatch(title) || _studyMaterials.hasMatch(title)) 'study',
    if (_workTask.hasMatch(title) || _clientTask.hasMatch(title)) 'work',
    if (_healthTask.hasMatch(title)) 'health',
    if (_familyOccasion.hasMatch(title)) 'personal',
  ];
  return matches.length == 1 && allowed.contains(matches.single)
      ? matches.single
      : null;
}

final _familyAppointment = RegExp(
  r'^\s*(?:take|drive|bring|pick\s+up|drop\s+off)\s+my\s+'
  '(?:$_familyMember)'
  r'\s+(?:to|from|at)\s+(?:(?:the|an?|their|her|his)\s+)?'
  r'(?:(?:football|basketball|hockey|soccer|school|medical)\s+)?'
  r'(?:game|match|practice|appointment|rehearsal|lesson)\b',
  caseSensitive: false,
);

TaskSchedulingHold? taskSchedulingHoldHint(String title) =>
    _familyAppointment.hasMatch(title)
    ? const TaskSchedulingHold(reason: TaskSchedulingHoldReason.appointmentTime)
    : null;
