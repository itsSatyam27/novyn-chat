import 'dart:math';
import 'package:flutter/material.dart';

class UnoGameScreen extends StatefulWidget {
  const UnoGameScreen({super.key, required this.variant, required this.username});
  final String variant;
  final String username;
  @override
  State<UnoGameScreen> createState() => _UnoGameScreenState();
}

class _Card {
  const _Card(this.color, this.value, {this.darkColor, this.darkValue});
  final String color, value;
  final String? darkColor, darkValue;
  String c(bool dark) => dark ? (darkColor ?? color) : color;
  String v(bool dark) => dark ? (darkValue ?? value) : value;
  bool get wild => color == 'Wild' || value.startsWith('Wild');
}

class _UnoGameScreenState extends State<UnoGameScreen> {
  final _rng = Random();
  final List<_Card> _draw = [], _discard = [], _mine = [], _bot = [];
  String _active = 'Red', _status = 'Your turn', _winner = '';
  int _turn = 0, _direction = 1, _stack = 0;
  bool _dark = false, _thinking = false, _unoCalled = false;
  bool get _flip => widget.variant == 'uno_flip';
  bool get _allWild => widget.variant == 'uno_all_wild';
  String get _name => switch (widget.variant) {
    'uno_flip' => 'UNO Flip', 'uno_all_wild' => 'UNO All Wild', _ => 'UNO Classic'
  };

  @override
  void initState() { super.initState(); _newGame(); }

  void _newGame() {
    _draw.clear(); _discard.clear(); _mine.clear(); _bot.clear();
    _turn = 0; _direction = 1; _stack = 0; _dark = false;
    _winner = ''; _status = 'Your turn'; _unoCalled = false;
    _makeDeck(); _draw.shuffle(_rng);
    for (var i = 0; i < 7; i++) { _mine.add(_take()); _bot.add(_take()); }
    var first = _take();
    while (first.wild && !_allWild) { _draw.add(first); _draw.shuffle(_rng); first = _take(); }
    _discard.add(first); _active = first.wild ? ['Red','Yellow','Green','Blue'][_rng.nextInt(4)] : first.c(false);
    if (first.value == 'Skip' || first.value == 'Reverse') _turn = 1;
    if (first.value == 'Draw Two') { _stack = 2; _turn = 1; }
    setState(() {});
    if (_turn == 1) _botMove();
  }

  String _darkColor(String c) => switch(c) {
    'Red'=>'Pink', 'Yellow'=>'Orange', 'Green'=>'Teal', 'Blue'=>'Purple', _=>c
  };

  void _makeDeck() {
    if (_allWild) {
      for (var i=0;i<4;i++) {
        _draw.addAll(const [_Card('Wild','Wild'),_Card('Wild','Wild Draw Two'),
          _Card('Wild','Wild Skip'),_Card('Wild','Wild Reverse')]);
      }
      return;
    }
    for (final c in ['Red','Yellow','Green','Blue']) {
      _draw.add(_Card(c,'0',darkColor:_darkColor(c),darkValue:'1'));
      for (var n=1;n<=9;n++) for(var k=0;k<2;k++) {
        _draw.add(_Card(c,'$n',darkColor:_darkColor(c),darkValue:'${(n+1)%10}'));
      }
      for(var k=0;k<2;k++) {
        for(final v in ['Skip','Reverse','Draw Two']) {
          _draw.add(_Card(c,v,darkColor:_darkColor(c),
            darkValue:v=='Skip'?'Draw Five':v=='Reverse'?'Reverse':'Skip Everyone'));
        }
      }
    }
    for(var i=0;i<4;i++) {
      _draw.add(const _Card('Wild','Wild',darkColor:'Wild',darkValue:'Wild'));
      _draw.add(const _Card('Wild','Wild Draw Four',darkColor:'Wild',darkValue:'Wild Draw Color'));
    }
    if(_flip) for(final c in ['Red','Yellow','Green','Blue']) {
      _draw.add(_Card(c,'Flip',darkColor:_darkColor(c),darkValue:'Flip'));
    }
  }

  _Card _take() {
    if(_draw.isEmpty && _discard.length>1) {
      final top=_discard.removeLast(); _draw.addAll(_discard);
      _discard.clear(); _discard.add(top); _draw.shuffle(_rng);
    }
    return _draw.isEmpty ? const _Card('Wild','Wild') : _draw.removeLast();
  }
  _Card get _top => _discard.last;

  bool _legal(_Card c) {
    if(_allWild) return true;
    if(_stack>0) return ['Draw Two','Wild Draw Four','Draw Five','Wild Draw Color','Skip Everyone'].contains(c.v(_dark));
    return c.wild || c.c(_dark)==_active || c.v(_dark)==_top.v(_dark);
  }

  Future<void> _play(int i) async {
    if(_turn!=0 || _winner.isNotEmpty || _thinking) return;
    final card=_mine[i];
    if(!_legal(card)) { _snack('Match the colour or number first.'); return; }
    String? chosen;
    if(card.wild) chosen=await _pickColor();
    if(card.wild && chosen==null) return;
    setState(() {
      _mine.removeAt(i); _discard.add(card);
      _active=chosen ?? card.c(_dark);
      _effect(card, human:true);
      final missedUno = _mine.length == 1 && !_unoCalled;
      if (missedUno) {
        _mine.add(_take());
        _mine.add(_take());
      }
      _unoCalled = false;
      if(_mine.isEmpty) _winner=widget.username;
      _status=_winner.isNotEmpty?'You won!':missedUno?'UNO missed! Two-card penalty':_turn==1?'Bot is up':'Your turn';
    });
    if(_winner.isEmpty && _turn==1) _botMove();
  }

  Future<String?> _pickColor() => showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
    title:const Text('Choose a colour'),
    content:Wrap(spacing:10,children:['Red','Yellow','Green','Blue'].map((c)=>InkWell(
      onTap:()=>Navigator.pop(ctx,c),child:Container(width:48,height:48,
      decoration:BoxDecoration(color:_paint(c),shape:BoxShape.circle)))).toList()),
  ));

  void _effect(_Card card,{required bool human}) {
    final v=card.v(_dark);
    if(_flip && v=='Flip') { _dark=!_dark; _active=card.c(_dark); _turn=human?1:0; return; }
    if(v=='Reverse' || v=='Skip' || v=='Wild Skip' || v=='Skip Everyone') {
      _direction = v == 'Reverse' ? -_direction : _direction;
      _turn = human ? 0 : 1;
    } else if(v=='Draw Two'||v=='Wild Draw Two'||v=='Wild Draw Four'||v=='Wild Draw Color'||v=='Draw Five') {
      if(v=='Draw Two'||v=='Wild Draw Two') _stack+=2;
      if(v=='Wild Draw Four'||v=='Wild Draw Color') _stack+=4;
      if(v=='Draw Five') _stack+=5;
      _turn=human?1:0;
    } else { _turn=human?1:0; }
  }

  void _drawForMe() {
    if(_turn!=0 || _thinking || _winner.isNotEmpty) return;
    setState(() {
      final count=_stack>0?_stack:1;
      for(var i=0;i<count;i++) _mine.add(_take());
      _stack=0; _turn=1; _status='Bot is up';
    });
    _botMove();
  }

  Future<void> _botMove() async {
    if(!mounted || _winner.isNotEmpty) return;
    setState(()=>_thinking=true);
    await Future<void>.delayed(const Duration(milliseconds:700));
    if(!mounted || _winner.isNotEmpty) return;
    setState(() {
      if(_stack>0) {
        for(var i=0;i<_stack;i++) _bot.add(_take());
        _stack=0; _turn=0;
      } else {
        final candidates=<int>[];
        for(var i=0;i<_bot.length;i++) { if(_legal(_bot[i])) candidates.add(i); }
        if(candidates.isEmpty) {
          _bot.add(_take());
          if(_legal(_bot.last)) {
            final c=_bot.removeLast(); _discard.add(c);
            _active=c.wild?_botColor():c.c(_dark); _effect(c,human:false);
          } else { _turn=0; }
        } else {
          candidates.sort((a,b)=>_score(_bot[b]).compareTo(_score(_bot[a])));
          final c=_bot.removeAt(candidates.first); _discard.add(c);
          _active=c.wild?_botColor():c.c(_dark); _effect(c,human:false);
        }
        if(_bot.isEmpty) _winner='UNO Bot';
      }
      _thinking=false;
      _status=_winner.isNotEmpty?'Bot won this round':_turn==0?'Your turn':'Bot plays again';
    });
    if(_turn==1 && _winner.isEmpty) _botMove();
  }

  int _score(_Card c) => c.wild?3:(c.value.contains('Draw')||c.value=='Skip'||c.value=='Reverse'?2:1);
  String _botColor() {
    final counts=<String,int>{};
    for(final c in _bot) { if(c.c(_dark)!='Wild') counts[c.c(_dark)]=(counts[c.c(_dark)]??0)+1; }
    if(counts.isEmpty) return 'Red';
    return counts.entries.reduce((a,b)=>a.value>=b.value?a:b).key;
  }
  void _callUno() { if(_mine.length==2) setState(()=>_unoCalled=true); }
  void _snack(String s)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));

  Color _paint(String c)=>switch(c) {
    'Red'=>const Color(0xFFE53935),'Yellow'=>const Color(0xFFFBC02D),
    'Green'=>const Color(0xFF43A047),'Blue'=>const Color(0xFF1E88E5),
    'Pink'=>const Color(0xFFE91E9A),'Orange'=>const Color(0xFFFF8F00),
    'Teal'=>const Color(0xFF00897B),'Purple'=>const Color(0xFF6A1B9A),_=>Colors.black
  };

  Widget _card(_Card c,{bool hidden=false,bool compact=false,VoidCallback? tap}) {
    final value=hidden?'UNO':c.v(_dark);
    return GestureDetector(onTap:tap,child:Container(
      width:compact?38:62,height:compact?58:94,
      margin:const EdgeInsets.symmetric(horizontal:3,vertical:4),
      decoration:BoxDecoration(color:hidden?const Color(0xFF31245B):_paint(c.c(_dark)),
        borderRadius:BorderRadius.circular(10),border:Border.all(color:Colors.white,width:2),
        boxShadow:[BoxShadow(color:Colors.black.withValues(alpha:.18),blurRadius:4,offset:const Offset(1,2))]),
      child:Center(child:hidden?const Icon(Icons.style_rounded,color:Colors.white):
        Padding(padding:const EdgeInsets.all(3),child:FittedBox(child:Text(value,
          textAlign:TextAlign.center,style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900,
          fontSize:compact?10:14))))),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme=Theme.of(context); final colors=theme.colorScheme;
    return Scaffold(
      appBar:AppBar(title:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(_name,style:const TextStyle(fontWeight:FontWeight.w800)),
        Text(_dark?'Dark Side':'Light Side',style:theme.textTheme.labelSmall),
      ]),actions:[IconButton(tooltip:'Restart',onPressed:_newGame,icon:const Icon(Icons.refresh_rounded))]),
      body:SafeArea(child:Column(children:[
        const SizedBox(height:12),
        Row(mainAxisAlignment:MainAxisAlignment.center,children:[
          const CircleAvatar(child:Icon(Icons.smart_toy_rounded)),const SizedBox(width:8),
          Text('UNO Bot · ${_bot.length} cards',style:const TextStyle(fontWeight:FontWeight.w700)),
          const SizedBox(width:6),
          ...List.generate(min(5,_bot.length),(_)=>_card(const _Card('Blue','0'),hidden:true,compact:true)),
        ]),
        const Spacer(),
        Text(_status,style:theme.textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w800)),
        const SizedBox(height:18),
        Row(mainAxisAlignment:MainAxisAlignment.center,children:[
          Column(children:[Text('DRAW PILE',style:theme.textTheme.labelSmall),
            GestureDetector(onTap:_drawForMe,child:Container(width:66,height:98,
              decoration:BoxDecoration(color:const Color(0xFF302052),borderRadius:BorderRadius.circular(12),border:Border.all(color:Colors.white,width:2)),
              child:const Icon(Icons.style_rounded,color:Colors.white,size:30)))]),
          const SizedBox(width:30),
          Column(children:[Text('TOP CARD',style:theme.textTheme.labelSmall),_card(_top),
            Text(_active.toUpperCase(),style:TextStyle(color:_paint(_active),fontWeight:FontWeight.w900))]),
        ]),
        const Spacer(),
        Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
          Padding(padding:const EdgeInsets.only(left:16),child:Text('${widget.username} · ${_mine.length} cards',style:const TextStyle(fontWeight:FontWeight.w800))),
          TextButton.icon(onPressed:_mine.length==2?_callUno:null,icon:const Icon(Icons.campaign_rounded),label:const Text('UNO!')),
        ]),
        SizedBox(height:128,child:ListView.builder(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:12),
          itemCount:_mine.length,itemBuilder:(ctx,i)=>_card(_mine[i],tap:_turn==0&&!_thinking?()=>_play(i):null))),
        if(_winner.isNotEmpty)
          Padding(padding:const EdgeInsets.fromLTRB(16,4,16,16),child:Row(children:[
            Expanded(child:Text(_winner==widget.username?'You won the match!':'Bot won. Try again!',style:const TextStyle(fontWeight:FontWeight.w900))),
            FilledButton.icon(onPressed:_newGame,icon:const Icon(Icons.replay_rounded),label:const Text('Play again')),
          ]))
        else
          Padding(padding:const EdgeInsets.fromLTRB(16,4,16,16),child:Row(children:[
            Expanded(child:Text(_stack>0?'Draw stack: +$_stack':'Match by colour or number',style:theme.textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant))),
            FilledButton.icon(onPressed:_turn==0&&!_thinking?_drawForMe:null,icon:const Icon(Icons.add_rounded),label:const Text('Draw')),
          ])),
      ])),
    );
  }
}
