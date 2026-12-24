import 'proof.dart';

/// Extensional list induction. For a common output prefix of length m, prove
/// equality of the next length and of the value at *every* valid index j.
/// For destinations m initially includes their existing contents. The same
/// construction works for the trace of calls to a void callback.
extension Prefix on Proof {
  void emit(
    String value,
    String spec, {
    String take = 'true',
    String keep = 'true',
    bool destination = false,
    bool spread = false,
    String given = 'true',
    String label = 'output',
  }) {
    final actual = spread ? 'width($value)' : '1';
    final ref = spread ? 'width($spec)' : '1';
    final assumptions =
        '($given) && m>=0 && ${spread ? '$actual>=0 && $ref>=0' : 'true'}';
    final added = '(($take)?$actual:0)';
    final count = '(($keep)?$ref:0)';
    if (destination) {
      prove(
        '$label base',
        'initialLength>=0 && initialLength+0==initialLength',
        given: 'initialLength>=0',
      );
    } else {
      // The literal is empty. Consequently no output index is readable.
      prove('$label base', '!(0<=j && j<0)');
    }
    equal('$label size', 'm+$added', '($keep)?m+$ref:m', given: assumptions);
    final actualAt = spread ? 'at($value,j-m)' : value;
    final expectedAt = spread ? 'at($spec,j-m)' : spec;
    // The branch without emissions has no new positions. The old prefix
    // remains observable, so this obligation is satisfiable even for skips.
    equal(
      '$label item',
      'j<m ? oldItem(j) : $actualAt',
      'j>=m && ($keep) ? $expectedAt : oldItem(j)',
      given: '$assumptions && j>=0 && j<m+$count',
    );
    prove(
      '$label prefix is preserved',
      'j<m+$added && (j<m ? oldItem(j):$actualAt)==oldItem(j)',
      given: '$assumptions && j>=0 && j<m',
    );
  }
}

const indexed = 'final (index,element) in indexed';
const entries = 'final MapEntry(:key,:value) in entries';
const iterable = 'final element in this';
const transform = 'KtxIterableTransform';
const indices = 'KtxIterableIndexed';

void sequences(Book b) {
  final rule = b.rule;
  for (final (owner, loop, arg) in [
    (transform, iterable, 'element'),
    (indices, indexed, 'index,element'),
    ('KtxMap', entries, 'key,value'),
  ]) {
    final first = arg.split(',').first;
    final last = arg.split(',').last;
    final single = first == last;
    final input = single ? '«element|null»' : '«$first,$last|$last,$first»';
    final suffix = owner == indices
        ? 'Indexed'
        : owner == 'KtxMap'
        ? 'ToList'
        : '';
    final specs = <String, String>{
      if (!single) 'map$suffix': 'plain',
      if (!single) 'map${suffix}To': 'to',
      if (!single) 'flatMap${owner == indices ? "Indexed" : ""}': 'spread',
      'map${owner == indices ? "Indexed" : ""}NotNull': 'skip',
      if (single) 'mapNotNullTo': 'toSkip',
    };
    for (final MapEntry(key: id, value: kind) in specs.entries) {
      final to = kind.startsWith('to'),
          nullable = kind == 'skip' || kind == 'toSkip',
          spread = kind == 'spread';
      final p = rule(
        '$owner.$id',
        '${to ? "Append to the destination" : "Produce in iteration order"}${spread ? " all items of" : ""} ${nullable ? "non-null " : ""}transform($arg) results.',
      );
      final call = 'transform($input)';
      final comma =
          single ||
              owner == indices && !spread && !nullable ||
              owner == 'KtxMap' && !nullable
          ? ','
          : '';
      final [actual] = p.read(
        to
            ? '{ for($loop){${nullable ? "if($call case final result?)destination.add(result);" : "destination.add($call);"}}return destination;}'
            : '=> [for($loop)${nullable
                  ? "?"
                  : spread
                  ? "..."
                  : ""}$call$comma];',
      );
      p.emit(
        'f($actual)',
        'f($arg)',
        destination: to,
        spread: spread,
        take: nullable ? 'f($actual)!=nil' : 'true',
        keep: nullable ? 'f($arg)!=nil' : 'true',
      );
    }
    if (owner != 'KtxMap') {
      final negate = owner == transform;
      final p = rule(
        '$owner.${negate ? "filterNot" : "filterIndexed"}',
        'Keep the ordered subsequence where the predicate is ${!negate}.',
      );
      final [guard] = p.read(
        '=> [for($loop) if(«!predicate($arg)|predicate($arg)»)element,];',
      );
      p.emit(
        'element',
        'element',
        take: guard.startsWith('!') ? '!isMatch' : 'isMatch',
        keep: negate ? 'isMatch==false' : 'isMatch==true',
      );
    }
  }
  final held = rule(
    'asHeld',
    'Reuse lists, sets and queues. Otherwise materialize the iteration once.',
  );
  held.read(
    '=>iterable is List<T> || iterable is Set<T> || iterable is Queue<T>?iterable:iterable.toList(growable:false);',
  );
  held.equal(
    'identity',
    'isList||isSet||isQueue?source:copy',
    'isHeld?source:copy',
    given: 'isHeld==(isList||isSet||isQueue)',
  );
  held.equal(
    'contents',
    'isHeld ? at(source,j):at(copy,j)',
    'at(source,j)',
    given: 'at(copy,j)==at(source,j)',
  );
  for (final owner in [transform, 'KtxSet', 'KtxList']) {
    for (final mode in [
      'onEach',
      'onEachIndexed',
      if (owner == transform) 'forEachIndexed',
    ]) {
      final byIndex = mode.endsWith('Indexed');
      final hold = owner == transform && mode != 'forEachIndexed';
      final init = hold ? 'final elements=asHeld(this);' : '';
      final name = hold ? 'elements' : 'this';
      final description = mode == 'forEachIndexed'
          ? '.'
          : hold
          ? ', returning the held sequence.'
          : ', returning the receiver.';
      final p = rule(
        '${byIndex && owner == transform ? indices : owner}.$mode',
        'One ordered callback per element$description',
        [if (hold) 'asHeld'],
      );
      if (!byIndex) {
        p.read(
          '{ $init ${hold ? "elements." : ""}forEach(action); return $name; }',
        );
        p.emit('element', 'element', label: 'callback');
      } else {
        final loop = hold
            ? 'final (index,element) in elements.indexed'
            : indexed;
        final [args] = p.read(
          '{$init for($loop){action(«index,element|element,index»);}${mode == "forEachIndexed" ? "" : "return $name;"}}',
        );
        p.emit(
          'event($args)',
          'event(n,element)',
          given: 'n>=0 && index==n && m==n',
          label: 'callback',
        );
      }
    }
  }
  final flat = rule(
    'KtxIterableOfIterables.flatten',
    'Concatenation in outer and inner iteration order.',
  );
  flat.read('=>[for(final elements in this)...elements];');
  flat.emit('elements', 'elements', spread: true);
  final slice = rule(
    'KtxListSlice.slice',
    'Gather in index order, preserving repeated indices. The first invalid access raises RangeError.',
  );
  final [ix] = slice.read(
    '=>[for(final index in indices)this[«index|index+1»],];',
  );
  slice.equal(
    'invalid indices',
    '$ix<0 || $ix>=n',
    '!(0<=index && index<n)',
    given: 'n>=0',
  );
  slice.emit('read($ix)', 'read(index)', given: '0<=index && index<n');

  final unzip = rule(
    'KtxIterableOfPairs.unzip',
    'Both projections have the input length and preserve order.',
  );
  final [one, two] = unzip.read(
    '{final firsts=<A>[];final seconds=<B>[];for(final(first,second)in this){firsts.add(«first|second»);seconds.add(«first|second»);}return(firsts,seconds);}',
  );
  unzip.emit(one, 'first', label: 'left');
  unzip.emit(two, 'second', label: 'right');
  final part = rule(
    '$transform.partition',
    'Stable disjoint partition of occurrences, with matching items first.',
  );
  final [yes, no] = part.read(
    '{final matching=<T>[];final rest=<T>[];for($iterable){(predicate(element)?«matching|rest»:«matching|rest»).add(element);}return(matching,rest);}',
  );
  final lhs = '(isMatch ? ${yes == "matching"} : ${no == "matching"})';
  part.emit('element', 'element', take: lhs, keep: 'isMatch', label: 'matches');
  part.emit(
    'element',
    'element',
    take: '!$lhs',
    keep: '!isMatch',
    label: 'others',
  );
  part.prove('conservation', 'a+($lhs?1:0)+b+($lhs?0:1)==n+1', given: 'a+b==n');
  final distinct = rule(
    '$transform.distinctBy',
    'Emit exactly the first occurrence of each selector key.',
  );
  final [guard] = distinct.read(
    '{final seen=<K>{};return[for($iterable)if(«seen.add(selector(element))|!seen.add(selector(element))»)element,];}',
  );
  distinct.emit(
    'element',
    'element',
    take: guard.startsWith('!') ? 'isSeen' : '!isSeen',
    keep: 'hits==0',
    given: 'hits>=0 && (isSeen==(hits>0))',
  );
  distinct.equal(
    'seen after insertion',
    'isSeen || key==q',
    'hits+(key==q?1:0)>0',
    given: 'hits>=0 && (isSeen==(hits>0))',
  );
  _zip(b);
  _fold(b);
}

void _zip(Book b) {
  final zip = b.rule(
    '$transform.zipWith',
    'Transform corresponding positions through the shorter input.',
  );
  final [left, right] = zip.read(
    '''{ final first=iterator;final second=other.iterator;final result=<V>[];
  while(first.moveNext() && second.moveNext()){
    result.add(transform(«first|second».current,«first|second».current));
  }return result;}''',
  );
  const bounds = 'n>=0 && k>=0 && m>=0 && m<=n && m<=k';
  zip.prove('exit', 'm==(n<k?n:k)', given: '$bounds && !(m<n && m<k)');
  zip.prove(
    'progress',
    'm+1<=n && m+1<=k && n-(m+1)<n-m',
    given: '$bounds && m<n && m<k',
  );
  zip.emit(
    'f($left(m),$right(m))',
    'f(first(m),second(m))',
    given: '$bounds && m<n && m<k',
  );
  final pair = b.rule(
    '$transform.zip',
    'At each common index pair left then right.',
    ['$transform.zipWith'],
  );
  final [a, d] = pair.read('=>zipWith(other,(a,b)=>(«a|b»,«a|b»));');
  pair.equal('pair order', 'pair($a,$d)', 'pair(a,b)');
  final next = b.rule(
    '$transform.zipWithNext',
    'Emit exactly max(n-1,0) adjacent pairs.',
  );
  final [x, y, z] = next.read(
    '''{final iterator=this.iterator;if(!iterator.moveNext())return[];
  final result=<(T,T)>[];var current=iterator.current;while(iterator.moveNext()){
  final next=iterator.current;result.add((«current|next»,«current|next»));current=«next|current»;}return result;}''',
  );
  next.equal('empty and singleton', '0', 'n==0?0:n-1', given: 'n>=0 && n<=1');
  const given = 'm==n-1 && n>=1 && current==item(n-1) && next==item(n)';
  next.emit('pair($x,$y)', 'pair(item(m),item(m+1))', given: given);
  next.prove('advance', '$z==item(n) && m+1==n', given: given);
}

void _fold(Book b) {
  for (final ix in [false, true]) {
    final prefix = ix ? indices : transform;
    final suffix = ix ? 'Indexed' : '';
    final loop = ix ? indexed : iterable;
    final index = ix ? '«index|index+1»,' : '';
    final step = 'operation($index«accumulator|element»,«element|accumulator»)';
    for (final running in [true, if (ix) false]) {
      final id = '${running ? 'runningFold' : 'fold'}$suffix';
      final p = b.rule(
        '$prefix.$id',
        'Left fold ${running ? "emitting the seed and every prefix" : "returning the final accumulator"}${ix ? " with zero-based indices" : ""}.',
      );
      final args = p.read(
        running
            ? '{var accumulator=initial;return[accumulator,for($loop)accumulator=$step,];}'
            : '{var accumulator=initial;for($loop){accumulator=$step;}return accumulator;}',
      );
      final actual = 'op(${args.join(",")})',
          spec = 'op(${ix ? "n," : ""}prior,element)';
      const given = 'index==n && n>=0 && prior==accumulator';
      p.fold(
        'initial',
        'seed',
        actual,
        spec,
        given: given,
        baseGiven: 'seed==initial',
      );
      if (running) {
        p.emit(actual, spec, given: '$given && m==n+1');
        p.prove('prefix count', 'm+1==n+2', given: 'm==n+1');
      }
    }
    final scan = b.rule(
      '$prefix.scan$suffix',
      'Same prefix values and seed as runningFold$suffix.',
      ['$prefix.runningFold$suffix'],
    );
    final args = scan.read('=>runningFold$suffix(«initial|null»,operation);');
    scan.call('$prefix.runningFold$suffix', [...args, 'op'], ['initial', 'op']);

    for (final running in [false, true]) {
      final id = running
          ? 'runningReduce$suffix'
          : ix
          ? 'reduceIndexed'
          : 'reduceOrNull';
      final helper = ix && !running;
      final p = b.rule(
        helper ? '_reduceIndexed' : '$prefix.$id',
        'Left reduction seeded with element zero${ix ? ", first callback index one" : ""}.${helper
            ? " Input is nonempty."
            : running
            ? " Empty returns []."
            : " Empty returns null."}',
      );
      final init = helper
          ? ''
          : 'final iterator=this.iterator;if(!iterator.moveNext())return ${running ? "[]" : "null"};';
      final args = p.read('''{$init
       var accumulator=iterator.current;${running ? "final result=[accumulator];" : ""}
       ${ix ? "for(var index=«1|0»;iterator.moveNext();index++)" : "while(iterator.moveNext())"}{
       accumulator=${step.replaceAll('element', 'iterator.current')};${running ? "result.add(accumulator);" : ""}}
       return ${running ? "result" : "accumulator"};}''');
      if (ix) p.equal('first callback index', args.removeAt(0), '1');
      final actual =
          'op(${args.join(",").replaceAll("iterator.current", "item(n)")})';
      final spec = 'op(${ix ? "n," : ""}prior,item(n))';
      const given = 'index==n && n>=1 && accumulator==prior';
      p.fold(
        'current',
        'item(0)',
        actual,
        spec,
        given: given,
        baseGiven: 'current==item(0)',
      );
      p.equal('number of callbacks', 'n>0?n-1:0', 'n<=1?0:n-1', given: 'n>=0');
      if (running) p.emit(actual, spec, given: '$given && m==n');
    }
  }
  for (final nullable in [true, false]) {
    final p = b.rule(
      '$indices.reduceIndexed${nullable ? "OrNull" : ""}',
      'One pass. On empty ${nullable ? "return null" : "throw StateError"}, otherwise reduce from index one.',
      ['_reduceIndexed', if (!nullable) 'noElement'],
    );
    final [test] = p.read(
      nullable
          ? '{final iterator=this.iterator; return «iterator.moveNext()|!iterator.moveNext()»?_reduceIndexed<T>(iterator,operation):null;}'
          : '{final iterator=this.iterator;if(!«iterator.moveNext()|!iterator.moveNext()»)throw noElement();return _reduceIndexed(iterator,operation);}',
    );
    final empty = nullable ? 'nil' : 'error';
    p.equal(
      'result',
      '${test.startsWith("!") ? "n==0" : "n!=0"}?reduced:$empty',
      'n>0?reduced:$empty',
      given: 'n>=0',
    );
  }
}
