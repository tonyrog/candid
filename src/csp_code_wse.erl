%%% The code view's renderer for the browser: csp_code decides what the view
%%% shows, this writes it as html and lights it through wse.
%%%
%%% THE CONTRACT is the ids and the classes. csp_code names every piece --
%%% a rule's row r<N>, its coil k<N>, its contacts k<N>_<I> in walk order, a
%%% gate header g<I>, a trace cell tr_<Col>_<Step>, a signal sl_<N> / sv_<N>,
%%% a value m_<N> / v_<N>, csp_st -- and paints them with class names: ct t
%%% (holds), ct u (cannot tell), co nx (will fire), co on (fired), rw off (its
%%% block is not in force), hd t, cur, bad, any.
%%% A renderer builds the pieces under those ids and shows the classes in its
%%% own way; css/1 is this one's.
%%%
%%% The rungs are the exception: csp_ladder lays them out and colours them by
%%% their classes, and this only draws its ops on a <canvas>. A click on it
%%% comes back as `xy=X,Y'.

-module(csp_code_wse).

-include("candid.hrl").
-define(FONT, "13px monospace").
-define(LINE_H, 16).                      % px, a line of ?FONT

-export([new/4, metrics/2, shown/3, rungs/6, draw/3, paint/4, answer/5]).
-export([edit_status/3, see/4]).


css(C) ->
    Fill = fun(K) -> ["color-mix(in srgb,", maps:get(K, C), " 25%,#111)"] end,
    Ink = fun(K) -> ["color-mix(in srgb,", maps:get(K, C), " 35%,#fff)"] end,
    Col = fun(K) -> maps:get(K, C) end,
    lists:flatten(
      [".cv{font:13px monospace;color:#bbb}"
       %% The head stays over the rungs while they scroll.
       ".cv .hd{position:sticky;top:0;z-index:1;background:#121212;"
       "  padding:2px 0 0 0}"
       ".cv .st{color:#c8c8c8;white-space:pre;margin-bottom:4px;"
       "  overflow:hidden;text-overflow:ellipsis}"
       ".cv .bar{display:flex;flex-wrap:wrap}"
       ".cv .bar button{font:12px monospace;padding:2px 8px;margin:0 4px 6px 0;"
       "  border:1px solid #555;background:#333;color:#ccc}"
       ".cv .bar button.sel{background:#3af;color:#111;font-weight:bold}"
       %% A table: the cells share their borders, one line between two.
       ".vals{display:grid;grid-template-columns:repeat(auto-fill,"
       "  minmax(150px,1fr));margin:0 1px 10px 0;color:#888;"
       "  font:13px monospace}"
       ".vals span{border:1px solid #3a3a3a;margin:0 -1px -1px 0;"
       "  padding:2px 8px}"
       ".vals b{color:#ddd;font-weight:normal;float:right}"
       ".vals i{color:#8ab}"
       %% The top frame: what was clicked, a trace from the solver.
       ".md{font:13px monospace;color:#bbb}"
       ".md button,.md select{font:12px monospace;padding:2px 8px;"
       "  margin-left:4px;border:1px solid #555;background:#333;color:#ccc}"
       ".md button+button{margin-left:-1px}"
       ".md .res{margin:6px 0 4px 0;white-space:pre-wrap;color:#aaa;"
       "  max-height:30vh;overflow:auto}"
       ".md .res.bad{color:", Col(unwant), "}"
       ".md .res.ok{color:", Col(true), "}"
       ".md table{border-collapse:collapse;margin:2px 0 8px 0}"
       ".md td,.md th{border:1px solid #3a3a3a;padding:1px 8px;"
       "  text-align:right}"
       ".md th{color:#8ab;font-weight:normal}"
       ".md td.g{color:", Col(want), "}"
       ".md td.any{color:#555}"
       ".md .hid{display:none}"
       ".md td.cur,.md th.cur{background:", Fill(want), "}"
       ".md td.bad{background:", Fill(unwant), ";color:", Ink(unwant), "}"
       ".cv .bind{color:#8ab;margin-bottom:8px}"
       ".cv canvas{display:block}"]).

%%% ----------------------------------------------------------------- view

%% The view, hidden, with its head -- the editor's status line and the tab
%% buttons, which stay over the rungs while they are scrolled -- an object's
%% values, and the canvas; what was clicked in the top frame's row, a trace
%% from the solver and the program's own values below it. Where is what the
%% panel made for it (candid_wse:panel/3); Spec: the colours. Back: the
%% handles, the event id among them -- what the browser sends on it is
%% `tab=I', the editor's `xy=X,Y', `dxy=X,Y', `sel=X0,Y0,X1,Y1',
%% `focus=on|off', `page=N' and `key=Name', and the trace's buttons.
new(Ws, Where, Tabs, #{colours := Colours}) ->
    #{code := Parent, top := Top} = Where,
    Style = wse:createElement(Ws, "style"),
    wse:set(Ws, Style, "textContent", candid_wse:u(css(Colours))),
    wse:appendChild(Ws, Parent, Style),
    {ok, Ev} = wse:create_event(Ws),
    Notify = fun(Tag) -> wse:newf(Ws, "", "{ Wse.notify(" ++
				      integer_to_list(Ev) ++ ", " ++ Tag ++
				      "); }")
	     end,
    Box = wse:createElement(Ws, "div"),
    wse:setStyle(Ws, Box, "display:none"),
    Head = wse:createElement(Ws, "div"),
    wse:set(Ws, Head, "className", "hd"),
    Status = wse:createElement(Ws, "div"),
    wse:set(Ws, Status, "className", "st"),
    wse:set(Ws, Status, "textContent", candid_wse:u("\x{00A0}")),
    wse:appendChild(Ws, Head, Status),
    Bar = wse:createElement(Ws, "div"),
    wse:set(Ws, Bar, "className", "bar"),
    Btns = case Tabs of
	       [_] -> [];
	       _ ->
		   [begin
			B = wse:createElement(Ws, "button"),
			wse:appendChild(Ws, B, wse:createTextNode(Ws, candid_wse:u(Name))),
			wse:set(Ws, B, "onclick",
				Notify("'tab=" ++ integer_to_list(I) ++ "'")),
			wse:appendChild(Ws, Bar, B),
			B
		    end || {I, #{name := Name}} <- enum(Tabs)]
	   end,
    wse:appendChild(Ws, Head, Bar),
    Body = wse:createElement(Ws, "div"),
    Canvas = wse:createElement(Ws, "canvas"),
    wse:appendChild(Ws, Box, Head),
    wse:appendChild(Ws, Box, Body),
    wse:appendChild(Ws, Box, Canvas),
    wse:appendChild(Ws, Parent, Box),
    %% A trace from the solver, and below it the values.
    Res = wse:createElement(Ws, "div"),
    wse:set(Ws, Res, "className", "md"),
    wse:appendChild(Ws, Top, Res),
    #{vars := MainVars} = hd(Tabs),
    Vals = wse:createElement(Ws, "div"),
    wse:set(Ws, Vals, "innerHTML", candid_wse:u(lists:flatten(vals("m_", none, MainVars)))),
    wse:appendChild(Ws, Top, Vals),
    Paint = wse:newf(Ws, "a,b",
		     "{ for (var i = 0; i < a.length; i += 2) {"
		     "    var e = document.getElementById(a[i]);"
		     "    if (e) e.className = a[i+1]; }"
		     "  for (var i = 0; i < b.length; i += 2) {"
		     "    var e = document.getElementById(b[i]);"
		     "    if (e) e.textContent = b[i+1]; } }"),
    %% The canvas: its picture, the mouse, the keys and the zoom (js/0).
    Setup = wse:newf(Ws, "c,right,head,ev", js()),
    wse:cast(Ws, Setup, "call", [null, Canvas, Parent, Head, Ev]),
    Draw = wse:newf(Ws, "c,w,h,ops", "{ CspCode.draw(c, w, h, ops); }"),
    See = wse:newf(Ws, "c,y0,y1", "{ CspCode.see(c, y0, y1); }"),
    #{box => Box, body => Body, canvas => Canvas, draw => Draw, see => See,
      status => Status, tab_buttons => Btns, event => Ev, paint => Paint,
      res => Res}.

%%% ------------------------------------------------------------- the canvas
%%%
%%% As the desktop's (csp_code_wx). csp_code lays out and hit-tests at 100 %;
%%% the canvas is drawn ZOOMED, and a click is scaled back. Ctrl + wheel, or
%%% ctrl + up/down once the canvas has the focus (a click gives it), zooms
%%% at the mouse: the point under it stays there. Ctrl + 0 is 100 % again.
%%%
%%% A KEY goes as its name, as caned_keys names a wx key ("left", "C-x",
%%% "S-tab", "å"); candid_wse reads it by the key table. Before a page up or
%%% down, how many rows a page is. A key the editor takes is not the
%%% browser's: Tab does not leave the canvas, C-s does not save the page.
js() ->
    "{ if (!window.CspCode) window.CspCode = {"
    "  zooms: [2.0, 1.0, 0.75, 0.5, 0.25],"
    "  special: {ArrowLeft:'left', ArrowRight:'right', ArrowUp:'up',"
    "    ArrowDown:'down', Enter:'return', Escape:'escape',"
    "    Backspace:'backspace', Delete:'delete', Insert:'insert', Tab:'tab',"
    "    PageUp:'pgup', PageDown:'pgdn', Home:'home', End:'end', F1:'f1',"
    "    F2:'f2', F3:'f3'},"
    "  name: function(e) {"
    "    var g = e.getModifierState && e.getModifierState('AltGraph');"
    "    var c = e.ctrlKey && !g, m = e.altKey && !g;"
    "    var n = this.special[e.key];"
    "    if (n) return (c ? 'C-' : '') + (m ? 'M-' : '') +"
    "      (e.shiftKey ? 'S-' : '') + n;"
    "    if (Array.from(e.key).length != 1) return null;"
    "    if (c) return 'C-' + e.key.toLowerCase();"
    "    return (m ? 'M-' : '') + e.key; },"
    "  draw: function(c, w, h, ops) {"
    "    if (w >= 0) { c._w = w; c._h = h; }"
    "    c._ops = JSON.parse(ops); this.paint(c); },"
    "  paint: function(c) {"
    "    var r = window.devicePixelRatio || 1, z = c._z;"
    "    c.width = Math.round(c._w * z * r); c.height = Math.round(c._h * z * r);"
    "    c.style.width = Math.round(c._w * z) + 'px';"
    "    c.style.height = Math.round(c._h * z) + 'px';"
    "    var x = c.getContext('2d');"
    "    x.setTransform(r * z, 0, 0, r * z, 0, 0);"
    "    x.clearRect(0, 0, c._w, c._h); x.textBaseline = 'top';"
    "    c._ops.forEach(function(o) {"
    "      x.setLineDash(o[o.length - 1] ? [3, 3] : []);"
    "      if (o[0] == 'r') {"
    "        x.beginPath(); x.roundRect(o[1], o[2], o[3], o[4], o[5]);"
    "        if (o[6]) { x.fillStyle = o[6]; x.fill(); }"
    "        if (o[7]) { x.lineWidth = 1; x.strokeStyle = o[7]; x.stroke(); } }"
    "      else if (o[0] == 'l') {"
    "        x.beginPath(); x.moveTo(o[1], o[2]); x.lineTo(o[3], o[4]);"
    "        x.lineWidth = o[6]; x.strokeStyle = o[5]; x.stroke(); }"
    "      else {"
    "        x.font = (o[5] ? 'bold ' : '') + '" ?FONT "';"
    "        x.fillStyle = o[4]; x.fillText(o[3], o[1], o[2]); } }); },"
    "  at: function(c, e) {"
    "    var b = c.getBoundingClientRect();"
    "    return [Math.floor((e.clientX - b.left) / c._z),"
    "            Math.floor((e.clientY - b.top) / c._z)]; },"
    "  zoom: function(c, z1, cx, cy) {"
    "    var right = c._right, b = c.getBoundingClientRect(), z0 = c._z;"
    "    if (cx === undefined) {"
    "      var rb = right.getBoundingClientRect();"
    "      cx = rb.left + rb.width / 2; cy = rb.top + rb.height / 2; }"
    "    var px = (cx - b.left) / z0, py = (cy - b.top) / z0;"
    "    c._z = z1; this.paint(c);"
    "    var b1 = c.getBoundingClientRect();"
    "    if (right.scrollLeft > 0) right.scrollLeft += b1.left + px * z1 - cx;"
    "    right.scrollTop += b1.top + py * z1 - cy; },"
    "  step: function(z, up) {"
    "    var zs = this.zooms;"
    "    if (up) { var u = zs.filter(function(x) { return x > z; });"
    "      return u.length ? u[u.length - 1] : z; }"
    "    var d = zs.filter(function(x) { return x < z; });"
    "    return d.length ? d[0] : z; },"
    "  see: function(c, y0, y1) {"
    "    var right = c._right, z = c._z, hd = c._head.offsetHeight;"
    "    var top = c.getBoundingClientRect().top -"
    "      right.getBoundingClientRect().top + right.scrollTop;"
    "    var a = top + y0 * z - 30, b = top + y1 * z + 30;"
    "    if (a < right.scrollTop + hd) right.scrollTop = a - hd;"
    "    else if (b > right.scrollTop + right.clientHeight)"
    "      right.scrollTop = b - right.clientHeight; } };"
    "  var K = window.CspCode, say = function(t) { Wse.notify(ev, t); };"
    "  c._z = 1.0; c._w = 0; c._h = 0; c._ops = [];"
    "  c._right = right; c._head = head; c.tabIndex = 0;"
    "  c.style.outline = 'none';"
    "  c.addEventListener('mousedown', function(e) {"
    "    if (e.button != 0) return;"
    "    e.preventDefault(); c.focus();"
    "    var p = K.at(c, e); c._press = [e.clientX, e.clientY, p];"
    "    say('xy=' + p[0] + ',' + p[1]); });"
    "  c.addEventListener('mouseup', function(e) {"
    "    var q = c._press; c._press = null;"
    "    if (!q || (Math.abs(e.clientX - q[0]) <= 4 &&"
    "               Math.abs(e.clientY - q[1]) <= 4)) return;"
    "    var p = K.at(c, e);"
    "    say('sel=' + q[2][0] + ',' + q[2][1] + ',' + p[0] + ',' + p[1]); });"
    "  c.addEventListener('dblclick', function(e) {"
    "    var p = K.at(c, e); say('dxy=' + p[0] + ',' + p[1]); });"
    "  c.addEventListener('focus', function() {"
    "    right.style.boxShadow = 'inset 0 0 0 2px " ++ ?FOCUS ++ "'; say('focus=on'); });"
    "  c.addEventListener('blur', function() {"
    "    right.style.boxShadow = ''; say('focus=off'); });"
    "  c.addEventListener('wheel', function(e) {"
    "    if (!e.ctrlKey || e.deltaY == 0) return;"
    "    e.preventDefault();"
    "    K.zoom(c, K.step(c._z, e.deltaY < 0), e.clientX, e.clientY); },"
    "    {passive: false});"
    "  c.addEventListener('keydown', function(e) {"
    "    var g = e.getModifierState && e.getModifierState('AltGraph');"
    "    if (e.ctrlKey && !g && !e.altKey &&"
    "        (e.key == 'ArrowUp' || e.key == 'ArrowDown' || e.key == '0')) {"
    "      e.preventDefault();"
    "      K.zoom(c, e.key == '0' ? 1.0 : K.step(c._z, e.key == 'ArrowUp'));"
    "      return; }"
    "    var n = K.name(e);"
    "    if (!n) return;"
    "    e.preventDefault();"
    "    if (n == 'pgup' || n == 'pgdn')"
    "      say('page=' + Math.max(1, Math.floor(right.clientHeight / c._z /"
    "                                ((" ++ integer_to_list(?LINE_H) ++ ") + 6)) - 2));"
    "    say('key=' + n); }); }".

enum(L) -> lists:zip(lists:seq(0, length(L) - 1), L).

%% The view shown or not.
shown(Ws, #{box := Box}, Show) ->
    wse:setStyle(Ws, Box, case Show of
			      true  -> "display:block";
			      false -> "display:none"
			  end).

%% The width of a character and the height of a line in ?FONT, which the
%% layout is made of (csp_ladder).
metrics(Ws, _H) ->
    F = wse:newf(Ws, "", "{ var x = document.createElement('canvas')"
		 ".getContext('2d'); x.font = '" ++ ?FONT ++ "';"
		 "  return Math.round(x.measureText('MMMMMMMMMM').width * 100); }"),
    {ok, W} = wse:call(Ws, F, "call", [null]),
    #{cw => W / 1000, ch => ?LINE_H}.

%% Tab I: its buttons, an object's bindings and values, and the canvas the
%% rungs are drawn on, Size big. Tab is csp_code's.
rungs(Ws, #{box := Box, body := Body, tab_buttons := Btns, canvas := C,
	    draw := D}, _Mode, I, Tab, {W, H}) ->
    wse:set(Ws, Box, "className", "cv"),
    [wse:set(Ws, B, "className", case J of I -> "sel"; _ -> "" end)
     || {J, B} <- enum(Btns)],
    wse:set(Ws, Body, "innerHTML", candid_wse:u(lists:flatten(head(Tab)))),
    wse:cast(Ws, D, "call", [null, C, W, H, "[]"]).

%% What the editor says -- a field being written and its choices, a
%% message -- over the canvas. Always its row, said or not: the canvas
%% under it does not go down a row and up again at every word.
edit_status(Ws, #{status := St}, Text) ->
    wse:set(Ws, St, "textContent", candid_wse:u(case Text of
						      "" -> "\x{00A0}";
						      _ -> Text
						  end)).

%% Rows Y0..Y1 of the picture (its own pixels) scrolled into sight, with a
%% row to spare: the cursor's node after a key moved it.
see(Ws, #{canvas := C, see := F}, Y0, Y1) ->
    wse:cast(Ws, F, "call", [null, C, Y0, Y1]).

%% csp_ladder's ops, the whole picture.
draw(Ws, #{canvas := C, draw := D}, Ops) ->
    wse:cast(Ws, D, "call", [null, C, -1, -1, json(Ops)]).

%% As its UTF-8 bytes: what wse sends as a string (candid_wse:u/1).
json(Ops) ->
    binary_to_list(iolist_to_binary(json:encode([op(O) || O <- Ops]))).

op({rect, X, Y, W, H, R, F, S, D}) ->
    [<<"r">>, X, Y, W, H, R, rgb(F), rgb(S), D];
op({line, X1, Y1, X2, Y2, C, W, D}) ->
    [<<"l">>, X1, Y1, X2, Y2, rgb(C), W, D];
op({text, X, Y, T, C, B}) ->
    [<<"t">>, X, Y, unicode:characters_to_binary(T), rgb(C), B, false].

rgb(none) -> false;
rgb({R, G, B}) ->
    iolist_to_binary(io_lib:format("rgb(~w,~w,~w)", [R, G, B])).

%% The classes and texts that changed: [Id, Class ...], [Id, Text ...].
paint(Ws, #{paint := F}, Cs, Ts) ->
    wse:cast(Ws, F, "call", [null, wse:array(Cs), wse:array(Ts)]).

%% An object's bindings and its values. The program's own values are in the
%% top frame, where they stay in view.
head(#{binds := none}) ->
    "";
head(#{binds := sim, src := F, sim := On, vars := Vars}) ->
    [["<div class='bind'>simulation ", esc(filename:basename(F)),
      case On of true -> " -- runs with the program"; false -> " -- off" end,
      "</div>"],
     vals("v_", none, Vars)];
head(Tab = #{binds := {M, Bs}, vars := Vars, prefix := P}) ->
    [["<div class='bind'>#", M, " ", maps:get(name, Tab), " ",
      esc(lists:join("  ", [csp_code:bind(B) || B <- Bs])), "</div>"],
     vals("v_", P, Vars)].

%% The values with no widget of their own, as a table; a #local in italics.
vals(_Pre, _Obj, []) -> "";
vals(Pre, Obj, Vars) ->
    ["<div class='vals'>",
     [begin
	  Full = case Obj of none -> N; _ -> Obj ++ "." ++ N end,
	  ["<span id='sv_", Full, "'>",
	   case K of local -> ["<i>", N, "</i>"]; var -> N end,
	   "<b id='", Pre, N, "'></b></span>"]
      end || {K, N} <- Vars],
     "</div>"].

esc(T) ->
    lists:flatmap(fun($<) -> "&lt;";
		     ($>) -> "&gt;";
		     ($&) -> "&amp;";
		     (C)  -> [C]
		  end, lists:flatten(T)).

buttons(Ev, Tags) ->
    [["<button onclick=\"Wse.notify(", integer_to_list(Ev), ",'", T, "')\">",
      case T of
	  "rstep" -> "step";
	  "up"    -> "&#9650;";
	  "down"  -> "&#9660;";
	  _       -> T
      end, "</button>"] || T <- Tags].

%% varp's answer: Cls is ok, bad or "" (asking), and with a trace found its
%% buttons, the line the walk writes (tr_ev) and the table (tr_tab).
answer(Ws, H = #{res := R}, Cls, Text, Trace) ->
    Table = case Trace of
		none -> "";
		{Rows, M, Names} ->
		    ["\n", buttons(maps:get(event, H),
				   ["up", "down", "live", "table", "replay", "rstep"]),
		     " <span id='tr_ev'></span>",
		     "<div id='tr_tab'>", table(Rows, M, Names), "</div>"]
	    end,
    wse:set(Ws, R, "className", "md res " ++ Cls),
    wse:set(Ws, R, "innerHTML", candid_wse:u(lists:flatten([esc(Text), Table]))).

%% The trace, a column per step. The abstracted guards become `L26?', the
%% choice of whether that rule may fire; St is shown by name.
table(Rows, M = #{states := Sts}, Names) ->
    Cols = csp_code:cols(Rows),
    Steps = lists:seq(0, length(Rows) - 1),
    Id = fun(C, I) -> [" id='", csp_code:tr_id(C, I), "'"] end,
    ["<table><tr><th></th>",
     [["<th", Id(step, I), ">", integer_to_list(I), "</th>"] || I <- Steps],
     "</tr>",
     [["<tr><th>", esc(csp_code:col_name(C)), "</th>",
       [cell(C, csp_code:signed(C, proplists:get_value(C, R), M), Sts, Names,
	     Id(C, I))
	|| {I, R} <- lists:zip(Steps, Rows)],
       "</tr>"] || C <- Cols],
     "</table>"].


cell(_C, '-', _Sts, _Names, Id) -> ["<td class='any'", Id, ">-</td>"];
cell("St", V, Sts, Names, Id) ->
    ["<td", Id, ">", case lists:keyfind(V, 2, Sts) of
			 {N, V} -> N;
			 false  -> maps:get(V, Names, integer_to_list(V))
		     end, "</td>"];
cell(_C, V, _Sts, _Names, Id) when is_integer(V) ->
    ["<td", Id, ">", integer_to_list(V), "</td>"];
cell(_C, V, _Sts, _Names, Id) when is_float(V) ->             % a Q16.16
    ["<td", Id, ">", csp_code:show(V), "</td>"];
cell(_C, V, _Sts, _Names, Id) ->
    ["<td", Id, ">", esc(V), "</td>"].

