import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/policy_host.dart' show createPolicy;
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';

void main() {
  test(
    'bound read keeps original fingerprint and re-prompts only its ID',
    () async {
      final f = Fixture();
      await f.start();
      final cap = f.app.capabilities;
      const name = 'read_file';
      await cap.changeMode(name, ApprovalMode.ask);
      final local = await cap.open(f.work);
      addTearDown(() => cap.release(local));
      final prompted = <String>[];
      Future<String> decide(Json p) async {
        prompted.add(p['toolCallId']);
        expect(p['offers'], ['once']);
        return 'deny';
      }

      String fingerprint(PolicyOptions policy) {
        final gate = createPolicy(
          policy,
          Workspace(f.work),
          null,
          f.support,
          [],
          (_) {},
        );
        return gate.decision(name, gate.tools[name]!, {
          'path': 'note.txt',
        })['fingerprint'];
      }

      final original = fingerprint(cap.policy(local, decide, {}));
      await cap.changeMode(name, ApprovalMode.auto);
      final policy = cap.policy(
        local,
        decide,
        {},
        pendingTools: {name},
        pendingIds: {'a'},
      );
      expect(fingerprint(policy), original);
      expect(await policy.decide!({'toolCallId': 'a', 'name': name}), 'deny');
      expect(await policy.decide!({'toolCallId': 'c', 'name': name}), 'once');
      expect(prompted, ['a']);
    },
  );
}
