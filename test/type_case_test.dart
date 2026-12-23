import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  ContractReport check(
    String body, {
    String target = "'/retry'",
    String params = 'State state',
  }) => checkContracts('''
/// @ensures case Failed() => $target
String? route($params) $body
''');

  test('matches literal routes in the selected type branch only', () {
    for (final body in [
      '{ if (state is Failed) { return "/retry"; } else { return null; } }',
      "{ if (state is Failed) return '/retry'; return login(); }",
      "=> state is Failed ? '/retry' : null;",
      "=> switch(state) { Failed() => '/retry', _ => null };",
    ]) {
      expect(check(body).issues, isEmpty, reason: body);
    }
  });

  test('distinguishes raw and processed types before checking the route', () {
    final issue = check(
      '{ if (state is Failure) return "/retry"; return null; }',
    ).issues.single;
    expect(issue.code, 'mapping_failed');
    expect(
      issue.message,
      contains('expected "state is Failed", found "state is Failure"'),
    );
    expect(issue.line, 2);
  });

  for (final branch in [
    "'/wrong'",
    'null',
    'url',
    'enabled ? "/retry" : null',
    r"'$prefix/retry'",
  ]) {
    test('rejects a branch returning $branch', () {
      expect(
        check('=> state is Failed ? $branch : null;').issues.single.code,
        'mapping_failed',
      );
    });
  }

  for (final body in [
    "=> other is Failed ? '/retry' : null;",
    "=> state is! Failed ? '/retry' : null;",
    "=> state is Failed && enabled ? '/retry' : null;",
    "{ if (state is Failed) { log(); return '/retry'; } return null; }",
    "{ if (flag) return null; if (state is Failed) return '/retry'; return null; }",
    "async => state is Failed ? '/retry' : null;",
  ]) {
    test('rejects ambiguous type branch $body', () {
      expect(check(body).issues.single.code, 'unsupported');
    });
  }

  test('refuses ambiguous inputs and interpolated contracts', () {
    const body = "=> state is Failed ? '/retry' : null;";
    expect(
      check(body, params: 'State state, State other').issues.single.code,
      'unsupported',
    );
    expect(
      check(body, target: r"'$prefix/retry'").issues.single.code,
      'invalid_contract',
    );
  });

  test(
    'matches shorthand and qualified enum results with the declared type',
    () {
      ContractReport classify(String rule, String value) => checkContracts('''
/// @ensures case Guest() => $rule
Access? classify(User u) => switch(u) {
  Guest() => $value, _ => null,
};
''');
      expect(classify('.read', 'Access.read').issues, isEmpty);
      expect(classify('Access.read', '.read').issues, isEmpty);
      expect(
        classify('.read', 'Other.read').issues.single.code,
        'mapping_failed',
      );
      expect(classify('.read', '.write').issues.single.code, 'mapping_failed');
      expect(
        classify('Other.read', '.read').issues.single.code,
        'invalid_contract',
      );
      expect(
        classify('.read', 'allowed ? .read : null').issues.single.code,
        'mapping_failed',
      );
    },
  );
}
