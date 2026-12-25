import 'dart:io';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

const transfer = '''
/// @requires n >= 0
/// @ensures result == n
int transfer(int n) {
  var left=n;
  var done=0;
  // @invariant left >= 0 && done >= 0 && left+done == n
  while(left>0){left--;done++;}
  return done;
}''';

const count = '''
/// @requires n >= 0
/// @ensures result == n
int count(int n, bool skip) {
  var count=0;
  // @invariant i >= 0 && i <= n && count == i
  for(var i=0;i<n;++i) {
    count+=1;
    if(skip) continue;
  }
  return count;
}''';

void passes(String source, [int n = 1]) {
  final report = checkContracts(source);
  expect(report.issues, isEmpty, reason: report.issues.join('\n'));
  expect(report.loopProofs, hasLength(n));
}

void fails(String source, String code) {
  final report = checkContracts(source);
  expect(
    report.issues.map((e) => e.code),
    contains(code),
    reason: report.issues.join('\n'),
  );
  expect(report.loopProofs, isEmpty);
}

void main() {
  test('uses an arbitrary head with the supplied invariant', () {
    passes(transfer);
    final report = checkContracts(transfer);
    expect(report.clauses, 3);
    expect(report.loopProofs.single.inferred, isTrue);
    expect(report.contracts.last, contains('transfer loop[1] @invariant'));
    fails(transfer.replaceFirst('done=0', 'done=1'), 'invariant_entry');
    fails(transfer.replaceFirst('done++;', ''), 'invariant_step');
    fails(transfer.replaceFirst('done++;', 'done+=2;'), 'possible_overflow');
    fails(transfer.replaceFirst('return done', 'return left'), 'unproved_exit');
    fails(transfer.replaceFirst('left--;done++;', 'continue;'), 'no_progress');
    fails(transfer.replaceFirst('left--;done++;', 'break;'), 'unproved_exit');
    fails(transfer.replaceFirst('left>0', 'left!=0'), 'missing_decreases');
    fails(
      transfer.replaceFirst('while', '// @decreases -left\n  while'),
      'negative_measure',
    );
    fails(
      transfer.replaceFirst('while', '// @decreases 1\n  while'),
      'no_progress',
    );
  });
  test('all continuing for paths take the updater, break bypasses it', () {
    passes(count);
    fails(
      count.replaceFirst('count+=1;', 'if(!skip) count+=1;'),
      'invariant_step',
    );
    fails(
      count.replaceFirst('continue;', 'break;').replaceFirst('count+=1;', ''),
      'invariant_step',
    );
    fails(count.replaceFirst('continue;', 'break;'), 'unproved_exit');
    fails(count.replaceFirst('i<n', 'i<=n'), 'possible_overflow');
    fails(
      count.replaceFirst('if(skip) continue;', 'if(skip) return 0;'),
      'unproved_exit',
    );
  });
  test('explicit measure, immutable inputs, bounded iteration arithmetic', () {
    passes(
      transfer.replaceFirst(
        'while(left>0)',
        '// @decreases left\n  while(left!=0)',
      ),
    );
    fails(transfer.replaceFirst('done++;', 'n++;'), 'unsupported');
    fails(transfer.replaceFirst('done++;', 'done=read();'), 'unsupported');
    fails(transfer.replaceFirst('done++;', 'done=left*done;'), 'unsupported');
    fails(transfer.replaceFirst('left--;', 'done=done++ + 1;'), 'unsupported');
    fails(transfer.replaceFirst('n >= 0', 'n > n'), 'impossible_requires');
    fails(transfer.replaceFirst('left >= 0', 'left => 0'), 'invalid_contract');
    fails(
      transfer.replaceFirst('@invariant', '@decreases'),
      'missing_invariant',
    );
    fails(transfer.replaceFirst('@invariant', '@invariants'), 'unattached');
    fails(transfer.replaceFirst('while', 'var a=1; while'), 'unattached');
  });
  test('nested induction, writes from inner loop are generalized', () {
    const pair = '''
/// @requires n >= 0
/// @ensures result == n
int nested(int n) {
  var j=0;
  // @invariant j >= 0 && j <= n
  while(j<n) {
    var end=j+1;
    // @invariant j >= 0 && j <= end && end <= n
    while(j<end) { j++; }
  }
  return j;
}''';
    passes(pair, 2);
    fails(pair.replaceFirst('end=j+1', 'end=j'), 'no_progress');
    fails(
      pair.replaceFirst('// @invariant j >= 0 && j <= end && end <= n', ''),
      'missing_invariant',
    );
  });
  final examples = File('example/invariants.dart').readAsStringSync();
  final scan = examples.substring(
    examples.indexOf('/// @ensures result == -1'),
    examples.indexOf('class const'),
  );
  final stops = examples.substring(examples.indexOf('class const'));
  test('first match includes a witness, the preceding prefix and absence', () {
    passes(scan);
    fails(
      scan.replaceFirst('if (samples[i] >', 'if (samples[i] >='),
      'unproved_exit',
    );
    fails(
      scan.replaceFirst('if (samples[i] >', 'if (samples[i] <'),
      'unproved_exit',
    );
    fails(scan.replaceFirst('return i;', 'return -1;'), 'unproved_exit');
    fails(
      scan.replaceFirst('i < samples.length;', 'i <= samples.length;'),
      'index_out_of_bounds',
    );
    fails(
      scan.replaceFirst('i < samples.length;', 'i < samples.length - 1;'),
      'unproved_exit',
    );
    fails(
      scan.replaceFirst('samples[i]', 'samples[i+1]'),
      'index_out_of_bounds',
    );
    fails(
      scan.replaceFirst('samples[i]', 'samples[samples[i]]'),
      'unsupported',
    );
    fails(scan.replaceFirst('return i;', 'samples[i]=1;'), 'unsupported');
    fails(
      scan.replaceFirst('k) => samples[k]', 'k) => samples[k-1]'),
      'index_out_of_bounds',
    );
    fails(
      scan.replaceFirst(
        'forall(0, i, (k) => samples[k]',
        'forall(0, i, (i) => samples[i]',
      ),
      'unsupported',
    );
    fails(
      scan.replaceFirst(
        'k) => samples[k] <= limit',
        'k) => forall(0, k, (j) => j < k)',
      ),
      'invalid_contract',
    );
  });

  test('reads and equality by fields follow direct imports', () {
    passes(stops);
    final cut = stops.indexOf('///');
    final model = stops.substring(0, cut);
    final view = "import 'stop.dart';\n${stops.substring(cut)}";
    fails(view, 'unsupported');
    final checked = checkContracts(view, imports: {'stop.dart': model});
    expect(checked.issues, isEmpty);
    expect(checked.loopProofs.single.invariants, hasLength(3));
    fails(
      stops.replaceFirst(' || left.name != right.name', ''),
      'invariant_step',
    );
    fails(
      stops.replaceFirst('if (a.length != b.length) return false;', ''),
      'index_out_of_bounds',
    );
    fails(
      stops
          .replaceFirst('final int id', 'var int id')
          .replaceFirst('class const', 'class'),
      'unsupported',
    );
    fails(stops.replaceFirst('String?', 'double?'), 'unsupported');
    fails(stops.replaceFirst('b[i]', 'b[0]'), 'unproved_exit');
  });

  test('negative, empty and shifted quantifier ranges', () {
    const adjacent = """
/// @ensures result == forall(1, xs.length, (j) => xs[j-1] <= xs[j])
bool ordered(List<int> xs) {
  if(xs.isEmpty) return true;
  // @invariant 1 <= i && i <= xs.length
  // @invariant forall(1, i, (j) => xs[j-1] <= xs[j])
  for(var i=1;i<xs.length;i++) {
    if(xs[i-1]>xs[i]) return false;
  }
  return true;
}""";
    passes(adjacent);
    fails(adjacent.replaceFirst('i-1]>xs[i]', 'i-1]>=xs[i]'), 'unproved_exit');
    fails(
      adjacent.replaceFirst('j-1] <= xs[j]', 'j-2] <= xs[j]'),
      'index_out_of_bounds',
    );
    fails(adjacent.replaceFirst('i-1]>xs[i]', 'i]>xs[i]'), 'invariant_step');
    fails(
      adjacent.replaceFirst('forall(1, xs.length', 'forall(-1, xs.length'),
      'index_out_of_bounds',
    );
  });
  test(
    'Boolean locals are fresh at the head, not fixed to their initial value',
    () {
      const flag = """
/// @ensures result
bool flag(int n) {
  var ok=true;
  // @invariant true
  while(n>0) {
    ok=false;
    break;
  }
  return ok;
}""";
      fails(flag, 'unproved_exit');
      passes(
        flag
            .replaceFirst('ok=false', 'ok=true')
            .replaceFirst('invariant true', 'invariant ok'),
      );
    },
  );
  for (final solver in [PurSolver.z3, PurSolver.cvc5]) {
    test('$solver checks the same loop obligations', () async {
      final v = await PurVerifier.start(solver: solver);
      addTearDown(v.close);
      final report = await v.check(transfer);
      expect(report.issues, isEmpty);
      expect(report.loopProofs, hasLength(1));
      expect(
        (await v.check(transfer.replaceFirst('left--;done++;', '')))
            .issues
            .single
            .code,
        'no_progress',
      );
      final checked = await v.check(examples);
      expect(checked.issues, isEmpty);
      expect(checked.loopProofs, hasLength(3));
      final mutant = await v.check(
        stops.replaceFirst(' || left.name != right.name', ''),
      );
      expect(mutant.issues.single.code, 'invariant_step');
      expect(mutant.loopProofs, isEmpty);
      expect(v.queries, greaterThan(0));
    }, skip: Platform.environment['SMTLIB_REQUIRE_SOLVERS'] != '1');
  }
}
