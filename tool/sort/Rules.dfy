// Theorems instantiated by lib/src/sort_induction.dart. A key is the rank
// in the requested preorder (already oriented for descending sorts).
// Origin labels distinguish equal values and repeated references.
datatype Item = Item(key: int, origin: int)

predicate Ordered(s: seq<Item>) {
  forall i,j :: 0 <= i < j < |s| ==> s[i].key <= s[j].key
}

predicate Stable(s: seq<Item>) {
  forall i,j :: 0 <= i < j < |s| && s[i].key == s[j].key ==>
    s[i].origin <= s[j].origin
}

predicate Result(a: seq<Item>, s: seq<Item>, stable: bool) {
  |a| == |s| && multiset(a) == multiset(s) &&
  Ordered(s) && (stable ==> Stable(s))
}

// The SDK may return any ordered permutation. The index comparison
// eliminates ambiguity among distinct occurrences with the same key.
lemma Indexed(a: seq<Item>, s: seq<Item>)
  requires multiset(a) == multiset(s)
  requires forall i,j :: 0 <= i < j < |s| ==>
    s[i].key < s[j].key ||
    (s[i].key == s[j].key && s[i].origin <= s[j].origin)
  ensures Result(a,s,true)
{
  assert |a| == |multiset(a)| && |s| == |multiset(s)|;
}

function Swap(a: seq<Item>, l: int, r: int): seq<Item>
  requires 0 <= l < r < |a|
{
  a[l := a[r]][r := a[l]]
}

lemma Reorder(a: seq<Item>, l: int, r: int, stable: bool)
  requires 0 <= l < r < |a|
  requires stable ==> Stable(a) && l+1 == r && a[l].key > a[r].key
  ensures multiset(Swap(a,l,r)) == multiset(a)
  ensures stable ==> Stable(Swap(a,l,r))
{
  var s := Swap(a,l,r);
  assert a == a[..l] + [a[l]] + a[l+1..r] + [a[r]] + a[r+1..];
  assert s == a[..l] + [a[r]] + a[l+1..r] + [a[l]] + a[r+1..];
  if stable {
    forall i,j | 0 <= i < j < |s| && s[i].key == s[j].key
      ensures s[i].origin <= s[j].origin
    {
      var x := if i == l then r else if i == r then l else i;
      var y := if j == l then r else if j == r then l else j;
      assert x < y && s[i] == a[x] && s[j] == a[y];
    }
  }
}

// The complete abstract step. Both permitted tie choices are checked.
// A stopped insertion must have an ordered, unchanged pair.
ghost method Pair(a: seq<Item>, l: int, r: int, stable: bool)
    returns (s: seq<Item>)
  requires 0 <= l < r < |a|
  requires stable ==> Stable(a) && l+1 == r
  ensures s == a || s == Swap(a,l,r)
  ensures |s| == |a| && multiset(s) == multiset(a)
  ensures stable ==> Stable(s)
  ensures s[l].key <= s[r].key
  ensures s[l].key <= a[l].key && s[l].key <= a[r].key
  ensures s[r].key >= a[l].key && s[r].key >= a[r].key
{
  var exchangeTie: bool :| true;
  if a[l].key > a[r].key || (a[l].key == a[r].key && !stable && exchangeTie) {
    Reorder(a,l,r,stable);
    s := Swap(a,l,r);
  } else {
    s := a;
  }
}

// The physical slot h may contain stale data. Project a logical list
// by replacing it with the saved item. A shift moves the hole one left.
// The exit assignment materializes that same logical list.
lemma Shift(a: seq<Item>, h: int, x: Item)
  requires 0 < h < |a|
  ensures a[h := a[h-1]][h-1 := x] == Swap(a[h := x], h-1,h)
{
}

// Every pair in the prefix is ordered except possibly pairs ending at h.
predicate Prefix(s: seq<Item>, end: int, h: int) {
  0 <= end <= |s| &&
  forall i,j :: 0 <= i < j < end && j != h ==> s[i].key <= s[j].key
}

lemma Stop(s: seq<Item>, end: int, h: int)
  requires 0 < h < end && Prefix(s,end,h) && s[h-1].key <= s[h].key
  ensures Prefix(s,end,0)
{
  forall i | 0 <= i < h
    ensures s[i].key <= s[h].key
  {
    if i < h-1 { assert s[i].key <= s[h-1].key; }
  }
}

lemma Advance(a: seq<Item>, s: seq<Item>, end: int, h: int)
  requires 0 < h < end && Prefix(a,end,h)
  requires s == a || s == Swap(a,h-1,h)
  requires s[h-1].key <= s[h].key
  ensures Prefix(s,end,h-1)
{
  forall i,j | 0 <= i < j < end && j != h-1
    ensures s[i].key <= s[j].key
  {
    if j == h && i < h-1 {
      assert a[i].key <= a[h-1].key;
    } else if j > h && h-1 <= i <= h {
      assert a[h-1].key <= a[j].key && a[h].key <= a[j].key;
    }
  }
}

ghost method Insertion(a: seq<Item>, stable: bool, startAtZero: bool)
    returns (s: seq<Item>)
  requires stable ==> Stable(a)
  ensures Result(a,s,stable)
{
  s := a;
  var p := if startAtZero then 0 else 1;
  while p < |a|
    invariant 0 <= p <= |a| || (p == 1 && |a| == 0)
    invariant |s| == |a| && multiset(s) == multiset(a)
    invariant stable ==> Stable(s)
    invariant p <= |s| ==> Prefix(s,p,0)
    decreases |a|-p
  {
    var h := p;
    while h > 0
      invariant 0 <= h <= p
      invariant |s| == |a| && multiset(s) == multiset(a)
      invariant stable ==> Stable(s)
      invariant Prefix(s,p+1,h)
      decreases h
    {
      var stop: bool :| true;
      if stop && s[h-1].key <= s[h].key {
        Stop(s,p+1,h);
        break;
      }
      var prev := s;
      s := Pair(prev,h-1,h,stable);
      Advance(prev,s,p+1,h);
      h := h-1;
    }
    p := p+1;
  }
}

// In a forward bubble pass or a right-end exchange pass we finalize
// position 'end'. The suffix from 'end+1' is already final. Exchange
// visits (end-1,end), (end-2,end), ... ; bubble visits (0,1), (1,2), ...
predicate Final(s: seq<Item>, start: int) {
  0 <= start <= |s| &&
  forall i,j :: 0 <= i < j < |s| && start <= j ==> s[i].key <= s[j].key
}

lemma Retain(a: seq<Item>, s: seq<Item>, l: int, r: int, start: int)
  requires 0 <= l < r < start && Final(a,start)
  requires s == a || s == Swap(a,l,r)
  ensures Final(s,start)
{
  forall i,j | 0 <= i < j < |s| && start <= j
    ensures s[i].key <= s[j].key
  {
    if i == l || i == r {
      assert a[l].key <= a[j].key && a[r].key <= a[j].key;
    }
  }
}

// An exchange scan may begin with its endpoint. Reading and writing one
// slot through two equal indices leaves the list unchanged.
lemma Self(a: seq<Item>, p: int)
  requires 0 <= p < |a|
  ensures a[p := a[p]][p := a[p]] == a
{
}

ghost method Pass(a: seq<Item>, end: int, stable: bool, adjacent: bool)
    returns (s: seq<Item>)
  requires 0 <= end < |a| && Final(a,end+1)
  requires stable ==> adjacent && Stable(a)
  ensures Final(s,end)
  ensures |s| == |a| && multiset(s) == multiset(a)
  ensures stable ==> Stable(s)
{
  s := a;
  var k := 0;
  while k < end
    invariant 0 <= k <= end
    invariant |s| == |a| && multiset(s) == multiset(a)
    invariant stable ==> Stable(s)
    invariant Final(s,end+1)
    invariant adjacent ==> (forall i :: 0 <= i < k ==> s[i].key <= s[k].key)
    invariant !adjacent ==> (forall i :: end-k <= i < end ==> s[i].key <= s[end].key)
    decreases end-k
  {
    var l,r := if adjacent then k else end-k-1, if adjacent then k+1 else end;
    var prev := s;
    s := Pair(prev,l,r,stable);
    Retain(prev,s,l,r,end+1);
    if adjacent {
      forall i | 0 <= i < k
        ensures s[i].key <= s[k+1].key
      { assert prev[i].key <= prev[k].key; }
    } else {
      forall i | end-k <= i < end
        ensures s[i].key <= s[end].key
      { assert prev[i].key <= prev[end].key; }
    }
    k := k+1;
  }
}

// A fixed-width bubble pass can compare further into the sorted suffix.
// Neither a pair of equal keys nor an ordered pair changes any rank.
ghost method Extra(a: seq<Item>, end: int, stable: bool, width: int)
    returns (s: seq<Item>)
  requires 0 <= end <= width < |a| && Final(a,end)
  requires stable ==> Stable(a)
  ensures Final(s,end)
  ensures |s| == |a| && multiset(s) == multiset(a)
  ensures stable ==> Stable(s)
{
  s := a;
  var k := end;
  while k < width
    invariant end <= k <= width
    invariant |s| == |a| && multiset(s) == multiset(a)
    invariant stable ==> Stable(s)
    invariant Final(s,end)
    decreases width-k
  {
    var prev := s;
    assert prev[k].key <= prev[k+1].key;
    s := Pair(prev,k,k+1,stable);
    forall i | 0 <= i < |s|
      ensures s[i].key == prev[i].key
    {}
    k := k+1;
  }
}

ghost method Sweeps(a: seq<Item>, stable: bool, adjacent: bool, extraPass: bool)
    returns (s: seq<Item>)
  requires stable ==> adjacent && Stable(a)
  ensures Result(a,s,stable)
{
  s := a;
  var end := |s|-1;
  var first := if extraPass then 0 else 1;
  while first <= end
    invariant -1 <= end < |a|
    invariant |s| == |a| && multiset(s) == multiset(a)
    invariant stable ==> Stable(s)
    invariant Final(s,end+1)
    decreases end+1
  {
    s := Pass(s,end,stable,adjacent);
    if adjacent {
      var width: int :| end <= width < |s|;
      s := Extra(s,end,stable,width);
    }
    end := end-1;
  }
}

// The opposite orientation is the same proof in reversed coordinates.
// Negation here acts on mathematical ranks, never on a Dart comparison.
function Flip(v: Item): Item {
  Item(-v.key, -v.origin)
}

function Mirror(a: seq<Item>): seq<Item> {
  seq(|a|, i requires 0 <= i < |a| => Flip(a[|a|-1-i]))
}

lemma Reflected(a: seq<Item>)
  ensures Mirror(Mirror(a)) == a
  ensures Ordered(a) ==> Ordered(Mirror(a))
  ensures Stable(a) ==> Stable(Mirror(a))
{
  var s := Mirror(a);
  forall i | 0 <= i < |a|
    ensures Mirror(s)[i] == a[i]
  { assert s[|s|-1-i] == Flip(a[i]); assert Mirror(s)[i] == Flip(s[|s|-1-i]); }
  forall i,j | 0 <= i < j < |s|
    ensures Ordered(a) ==> s[i].key <= s[j].key
    ensures Stable(a) && s[i].key == s[j].key ==> s[i].origin <= s[j].origin
  {
    assert s[i] == Flip(a[|s|-1-i]) && s[j] == Flip(a[|s|-1-j]);
  }
}

lemma Count(a: seq<Item>, item: Item)
  ensures multiset(Mirror(a))[Flip(item)] == multiset(a)[item]
  decreases |a|
{
  if |a| > 0 {
    var t := a[1..];
    assert a == [a[0]] + t;
    forall i | 0 <= i < |t|
      ensures Mirror(t)[i] == Mirror(a)[i]
    { assert t[|t|-1-i] == a[|a|-1-i]; }
    assert Mirror(a) == Mirror(t) + [Flip(a[0])];
    Count(t,item);
  }
}

lemma ReflectResult(a: seq<Item>, s: seq<Item>, stable: bool)
  requires Result(Mirror(a),s,stable)
  ensures Result(a,Mirror(s),stable)
{
  Reflected(s);
  forall x: Item
    ensures multiset(Mirror(s))[x] == multiset(a)[x]
  {
    Count(s,Flip(x));
    Count(a,x);
  }
}

lemma ReflectPair(a: seq<Item>, l: int, r: int)
  requires 0 <= l < r < |a|
  ensures Mirror(Swap(a,l,r)) == Swap(Mirror(a), |a|-1-r, |a|-1-l)
  ensures (a[l].key <= a[r].key) ==
          (Mirror(a)[|a|-1-r].key <= Mirror(a)[|a|-1-l].key)
{
  assert Mirror(a)[|a|-1-r] == Flip(a[r]);
  assert Mirror(a)[|a|-1-l] == Flip(a[l]);
  forall i | 0 <= i < |a|
    ensures Mirror(Swap(a,l,r))[i] == Swap(Mirror(a), |a|-1-r, |a|-1-l)[i]
  {
    assert Mirror(Swap(a,l,r))[i] == Flip(Swap(a,l,r)[|a|-1-i]);
  }
}

// Delayed exchange. Keep the position of a minimum of the scanned window
// and perform just one swap after that window reaches the end.
predicate Chosen(s: seq<Item>, p: int) {
  0 <= p <= |s| &&
  forall i,j :: 0 <= i < j < |s| && i < p ==> s[i].key <= s[j].key
}

lemma Place(a: seq<Item>, p: int, b: int)
  requires 0 <= p < b < |a| && Chosen(a,p)
  requires forall i :: p <= i < |a| ==> a[b].key <= a[i].key
  ensures Chosen(Swap(a,p,b),p+1)
{
  var s := Swap(a,p,b);
  forall i,j | 0 <= i < j < |s| && i <= p
    ensures s[i].key <= s[j].key
  {
    if i < p && (j == p || j == b) {
      assert a[i].key <= a[p].key && a[i].key <= a[b].key;
    } else if i == p {
      assert a[b].key <= a[p].key && a[b].key <= a[j].key;
    }
  }
}

// A scan from p itself compares one occurrence with itself at first.
ghost method Selection(a: seq<Item>, extraPass: bool, fromSelf: bool)
    returns (s: seq<Item>)
  ensures Result(a,s,false)
{
  s := a;
  var p := 0;
  var count := if extraPass then |a| else |a|-1;
  while p < count
    invariant 0 <= p <= |a| && Chosen(s,p)
    invariant |s| == |a| && multiset(s) == multiset(a)
    decreases count-p
  {
    var b,j := p, if fromSelf then p else p+1;
    while j < |s|
      invariant p <= b < |s| && p <= j <= |s| && b <= j && (b == j ==> j == p)
      invariant forall k :: p <= k < j ==> s[b].key <= s[k].key
      decreases |s|-j
    {
      var replaceTie: bool :| true;
      if s[b].key > s[j].key || (s[b].key == s[j].key && replaceTie) {
        b := j;
      }
      j := j+1;
    }
    if b != p {
      Place(s,p,b);
      Reorder(s,p,b,false);
      s := Swap(s,p,b);
    }
    p := p+1;
  }
}
