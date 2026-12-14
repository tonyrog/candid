%% Drives the panel against the recording wse and a real csp process.
%%
%%   make test
%%
%% Checks the three things the loop is for: that the widgets are DERIVED from
%% the declarations, that a click reaches csp and comes back as a lit lamp, and
%% that the trace keeps sampling when nothing changes.

-module(panel_test).

-export([run/0]).
-export([logger/1]).
-export([new/4, metrics/2, paint/4, answer/5,
	 shown/3, rungs/6, draw/3, edit_status/3, see/4]).   % the code view's ui in a test
-export([pane/2, show/3, say/4, clear/2, busy/3, event/2]).  % the chat's, here

-define(SETTLE, 600).

run() ->
    %% No chat: the stub numbers events in the order they are made, and the
    %% checks below know the panel's by number. chat_checks/0 has its own.
    _ = application:load(candid),
    application:set_env(candid, chat, off),
    register(wse_log, spawn(?MODULE, logger, [[]])),
    File = filename:join([code:lib_dir(), "..", "demo", "gate.csp"]),
    Demo = case filelib:is_regular(File) of
	       true  -> File;
	       false -> "demo/gate.csp"
	   end,
    {ok, Ast} = candyspeak:parse(Demo),

    %% 1. derivation
    Widgets = candid:widgets(Ast),
    expect("widgets derived from declarations",
	   Widgets =:= [{push, "Button", 1}, {lamp, "Led", 1}], Widgets),

    P = track_panel(spawn(fun() -> candid:run(fake_ws, "panel", Demo) end)),
    timer:sleep(?SETTLE),
    Before = calls(),

    %% 2. a click reaches csp and comes back
    P ! {notify, 1, local, "Button"},
    timer:sleep(?SETTLE),
    After = calls(),
    %% Led has no colour in its name, so it is red -- see candid:hue/1
    Lit = [X || X <- After -- Before, string:find(X, "#f44") =/= nomatch],
    expect("click lights the lamp", Lit =/= [], length(Lit)),

    %% 3. releasing it puts the lamp out again -- demo/gate.csp assigns every
    %%    cycle, so Led follows Button down. (demo/latch.csp does not, on
    %%    purpose: a guarded rule does nothing when its guard is false.)
    Mid = calls(),
    P ! {notify, 1, local, "Button"},
    timer:sleep(?SETTLE),
    Out = [X || X <- calls() -- Mid, string:find(X, "#251515") =/= nomatch],
    expect("releasing it puts the lamp out", Out =/= [], length(Out)),

    %% 4. the trace keeps moving after the program settles
    Quiet0 = length(samples(calls())),
    timer:sleep(?SETTLE),
    Quiet1 = length(samples(calls())),
    expect("trace samples while nothing changes", Quiet1 > Quiet0,
	   {Quiet0, Quiet1}),

    %% 5. picking another program tears the panel down and rebuilds it from
    %%    that file. demo/latch.csp has the same two pins, so the widgets match
    %%    but the behaviour does not: a guarded rule leaves the lamp lit.
    SelId = first_event(),
    Before5 = calls(),
    P ! {notify, SelId, local, latch_file()},
    timer:sleep(?SETTLE),
    New = calls() -- Before5,
    expect("picking another file rebuilds the panel",
	   [X || X <- New, string:find(X, "createElement select") =/= nomatch]
	   =/= [], length(New)),

    P ! stop,
    timer:sleep(200),

    %% 6. analog: the width comes from the declaration, and port 9 is the CPX
    %%    pixel strip rather than a magnitude.
    analog_checks(),
    node_checks(),
    uart_checks(),
    chat_checks(),

    %% 6b. the lamp colour comes from the name, and an unlabelled one is red
    Hues = [{N, element(1, candid:hue(N))}
	    || N <- ["Red","Yellow","Green","Led","Blue","GronLampa"]],
    expect("lamp colour taken from the name",
	   Hues =:= [{"Red","#f44"}, {"Yellow","#fd3"}, {"Green","#3f3"},
		     {"Led","#f44"}, {"Blue","#5af"}, {"GronLampa","#3f3"}],
	   Hues),

    %% 6c. an array declaration is one widget per element, and the dump's
    %%     unnamed entries are numbered back onto it. cpx_rotate.csp declares
    %%     its strip as `#analog P[10]:16` and had no pixels at all before.
    array_check(),

    %% 6d. home.csp's invariants actually hold. Both of these failed in the
    %%     first draft: the window check sat outside any #in block, so it ran
    %%     only in INIT and NORMAL and never in Home.
    home_checks(),

    %% 6e. a name is shown as it is -- no colour hidden in it -- and home.csp
    %%     says its lamps' colours with color=.
    {ok, Home} = candyspeak:parse("demo/home.csp"),
    HL = candid:looks(Home),
    Sfx = [{maps:get(label, maps:get(N, HL)), element(1, maps:get(colour, maps:get(N, HL)))}
	   || N <- ["Heater", "BathFan", "Siren"]],
    expect("the label is the name, the colour is annotated",
	   Sfx =:= [{"Heater","#f92"}, {"BathFan","#5af"}, {"Siren","#f44"}]
	   andalso element(1, candid:hue("Motor__Blue")) =:= "#5af", Sfx),

    %% 6f. the varp generator names states, so a gate reads `St == Home' rather
    %%     than `St == 3' -- unless the name is taken, in which case the number
    %%     stays, because defining it twice would shadow the other one.
    varp_gen_check(),
    varp_model_check(),
    varp_prop_check(),
    code_view_check(),

    %% 6g. #annotate picks the widget where the declaration cannot. Nothing in
    %%     `#digital NightButton in 6' says momentary or latching, and it should
    %%     not -- presentation is not in the language.
    annotate_check(),

    %% 6h. the XY plot: two channels that share an id are one picture, and the
    %%     canvas drives both of them.
    plot_check(),

    %% 6i. a #field is a window into a #buffer, which is what lets a socket
    %%     drive a plot.
    field_check(),

    %% 6j. the glass and the clock: shape=round, and a tick that can be changed
    %%     without the afterglow changing length.
    crt_check(),

    %% 6k. label, hidden, color, unit, scale, min and max mean the same thing
    %%     on every widget that can show them.
    look_check(),

    %% 6l. the log: what candyspeak says of a file it cannot parse, and what
    %%     csp says of a set it refuses.
    log_check(),

    %% 7. a program with no inputs at all still runs -- traffic.csp is driven
    %%    by its own timer, so the lamps must change with nobody touching
    %%    anything. That also proves the tick actually advances csp.
    traffic_check(),
    halt(0).

%% demo/xy.csp: two analog inputs, one plot. The things that can go wrong here
%% are the grouping (two declarations, one widget) and the steering (one pointer,
%% two values) -- so both are checked against a real csp rather than by eye.
plot_check() ->
    {ok, A} = candyspeak:parse("demo/xy.csp"),
    W = candid:widgets(A),
    expect("kind=plot on an analog in becomes a steerable plot channel",
	   W =:= [{plotin, "xin", 10}, {plotin, "yin", 10}], W),

    [G] = candid:plots(A),
    #{id := Id, x := X, ys := Ys} = G,
    expect("channels sharing an id are one plot, x and y as annotated",
	   Id =:= "plot1" andalso maps:get(name, X) =:= "xin" andalso
	   [maps:get(name, M) || M <- Ys] =:= ["yin"],
	   {Id, maps:get(name, X), [maps:get(name, M) || M <- Ys]}),

    %% The range is the declared width unless the annotation narrows it, and
    %% `scale'/`unit' are what a count means in the world -- 1023 counts of a
    %% 10-bit input at 0.000976 is one volt, which is the number on the knob.
    expect("the channel's range comes from the declaration",
	   maps:get(min, X) =:= 0 andalso maps:get(max, X) =:= 1023,
	   {maps:get(min, X), maps:get(max, X)}),
    Eng = lists:flatten(candid:eng(600, X)),
    expect("a scaled channel reads in engineering units",
	   Eng =:= "600  0.586 ms", Eng),
    Plain = lists:flatten(candid:eng(600, #{scale => 1, unit => ""})),
    expect("an unscaled channel is just the count", Plain =:= "600", Plain),

    %% No axis given: the first channel goes across and the rest up. A guess,
    %% and it says so on stdout -- but it must be THIS guess, because a plot
    %% drawn the other way round is a picture of something else.
    Bare = "#analog a:8 in unsigned 0\n#analog b:8 in unsigned 1\n"
	   "#annotate panel a kind=plot\n#annotate panel b kind=plot\n",
    Tmp = "/tmp/csp_plot_bare.csp",
    ok = file:write_file(Tmp, Bare),
    {ok, A2} = candyspeak:parse(Tmp),
    [G2] = candid:plots(A2),
    expect("no axis: the first channel is x, the rest y",
	   maps:get(name, maps:get(x, G2)) =:= "a" andalso
	   [maps:get(name, M) || M <- maps:get(ys, G2)] =:= ["b"],
	   G2),

    %% Only y channels: there is nothing to put across, so the beam sweeps and
    %% the plot degrades to an ordinary scope rather than drawing a vertical
    %% line and calling it an XY picture.
    OnlyY = "#analog c:8 in unsigned 0\n"
	    "#annotate panel c kind=plot axis=y\n",
    Tmp2 = "/tmp/csp_plot_y.csp",
    ok = file:write_file(Tmp2, OnlyY),
    {ok, A3} = candyspeak:parse(Tmp2),
    [G3] = candid:plots(A3),
    expect("a plot with no x channel sweeps instead",
	   maps:get(x, G3) =:= undefined andalso
	   [maps:get(name, M) || M <- maps:get(ys, G3)] =:= ["c"], G3),

    %% ...and the whole loop: the canvas drives csp, and csp comes back.
    flush(),
    P = track_panel(spawn(fun() -> candid:run(fake_ws, "panel", "demo/xy.csp")
			  end)),
    timer:sleep(?SETTLE),
    Id2 = plot_event(),
    Before = calls(),
    %% What the canvas handler sends: one notify per axis, same wire format a
    %% slider uses. Both land before the next tick commits them.
    P ! {notify, Id2, local, "xin=600"},
    P ! {notify, Id2, local, "yin=300"},
    timer:sleep(?SETTLE),
    New = calls() -- Before,
    expect("steering the canvas sets both channels in csp",
	   [X2 || X2 <- New, string:find(X2, "600  0.586 ms") =/= nomatch]
	   =/= [] andalso
	   [X3 || X3 <- New, string:find(X3, "300  0.293 V") =/= nomatch]
	   =/= [],
	   [X4 || X4 <- New, string:find(X4, "textContent") =/= nomatch]),
    expect("the beam is drawn with an afterglow decay each tick",
	   [K || {K, _} <- plot_keeps(New), K > 0.0, K < 1.0] =/= [],
	   length(New)),

    %% A SEGMENT, not a dot: five numbers per channel, and the pair at the
    %% front is where the beam was. Ten samples a second is a dotted line as
    %% dots and the signal as segments.
    Casts = plot_casts(calls()),
    expect("the beam is drawn as a segment from the last sample",
	   Casts =/= [] andalso lists:all(fun(C) -> length(C) =:= 5 end, Casts)
	   andalso [C || C <- Casts, hd(C) >= 0] =/= [],
	   lists:sublist(Casts, 3)),
    expect("the first sample has nothing to draw a segment from",
	   hd(hd(Casts)) =:= -1, hd(Casts)),

    %% ...and a jump of more than half the width across is a RETRACE, blanked
    %% the way a scope blanks it: without this a sweep draws a bright diagonal
    %% back over its own picture every cycle.
    P ! {notify, Id2, local, "xin=1000"},
    timer:sleep(?SETTLE),
    Mid2 = calls(),
    P ! {notify, Id2, local, "xin=20"},
    timer:sleep(?SETTLE),
    Jumped = plot_casts(calls() -- Mid2),
    expect("a jump across the picture is a retrace, not a line",
	   [C || C <- Jumped, hd(C) < 0] =/= [], Jumped),
    P ! stop,
    timer:sleep(300).

%% The arrays handed to the plot painter, oldest first. Scanned back into terms
%% rather than matched as text: the point of the check is the NUMBERS.
plot_casts(L) ->
    [Items || {_Keep, Items} <- plot_keeps(L)].

%% {Keep, Items} per plot cast: the decay and the beam it drew.
plot_keeps(L) ->
    [KI || X <- L,
	   Rest <- [string:prefix(X, "ASYNC cast call ")], Rest =/= nomatch,
	   KI <- [cast_array(Rest)], KI =/= none].

cast_array(Text) ->
    case erl_scan:string(Text ++ ".") of
	{ok, Toks, _} ->
	    case erl_parse:parse_term(Toks) of
		{ok, [null, _Ctx, _W, _H, Keep, _Round, _Clip, _Beam, _Dot,
		      _Glow, _Step, {array, Items}]} ->
		    {Keep, Items};
		_ -> none
	    end;
	_ -> none
    end.

%% The two things that only matter because the panel is looked at: a round face
%% and a tick you can turn up. Both have one trap each -- an unknown shape must
%% not silently draw something, and a faster tick must not wash the trail away.
crt_check() ->
    Src = "#analog x:10 in unsigned 0\n#analog y:10 in unsigned 1\n"
	  "#annotate panel x kind=plot axis=x id=crt shape=round persist=0.95\n"
	  "#annotate panel y kind=plot axis=y id=crt\n",
    Tmp = "/tmp/csp_crt.csp",
    ok = file:write_file(Tmp, Src),
    {ok, A} = candyspeak:parse(Tmp),
    [G] = candid:plots(A),
    %% ...and said on ONE channel: the glass and the phosphor belong to the
    %% picture, so they must not have to be repeated per channel.
    expect("shape=round and persist= are settings of the picture",
	   maps:get(round, G) =:= true andalso maps:get(persist, G) =:= 0.95,
	   {maps:get(round, G), maps:get(persist, G)}),

    %% A fixture and not demo/xy.csp: the DEFAULT is what is being checked, and
    %% hanging that on a demo file means the suite breaks the day someone makes
    %% that demo round -- which is a thing they should be free to do.
    Plain = "#analog p:10 in unsigned 0\n"
	    "#annotate panel p kind=plot axis=y id=flat\n",
    TmpP = "/tmp/csp_crt_plain.csp",
    ok = file:write_file(TmpP, Plain),
    {ok, B} = candyspeak:parse(TmpP),
    [G2] = candid:plots(B),
    expect("a plot that says nothing is square",
	   maps:get(round, G2) =:= false, maps:get(round, G2)),

    Bad = "#analog z:10 in unsigned 0\n"
	  "#annotate panel z kind=plot axis=y id=q shape=oval\n",
    Tmp2 = "/tmp/csp_crt_bad.csp",
    ok = file:write_file(Tmp2, Bad),
    {ok, A3} = candyspeak:parse(Tmp2),
    [G3] = candid:plots(A3),
    expect("a shape nobody knows is refused, not guessed at",
	   maps:get(round, G3) =:= false, maps:get(round, G3)),

    %% The afterglow is a TIME. The same persist= at a four times faster tick
    %% has to wash four times more gently, or asking for a faster tick would
    %% take the trail away -- which is when you most want it.
    Slow = candid:keep(0.9, 100),
    Fast = candid:keep(0.9, 25),
    expect("persistence is a time, not a number of frames",
	   abs(Slow - 0.9) < 0.001 andalso Fast > Slow andalso
	   abs(math:pow(Fast, 4) - Slow) < 0.001, {Slow, Fast}),
    expect("persist=0 is no trail, and it never holds forever",
	   candid:keep(0, 100) == 0.0 andalso candid:keep(1, 100) < 1.0,
	   {candid:keep(0, 100), candid:keep(1, 100)}),

    %% The decay reaches the background. The browser does it, so the test is
    %% the same arithmetic: a wash of alpha 0.1 stalls five levels short; a
    %% truncated multiply cannot stall, because it always takes at least one.
    Wash = decay(fun(D) -> D - round(0.1 * D) end, 60),
    Trunc = decay(fun(D) -> trunc(D * 0.9) end, 60),
    expect("the afterglow decays all the way to the background",
	   Wash > 0 andalso Trunc =:= 0, {Wash, Trunc}),

    %% The beam: one setting of the picture, said once, like the glass.
    Thin = "#analog x:10 in unsigned 0\n#analog y:10 in unsigned 1\n"
	   "#annotate panel x kind=plot axis=x id=t beam=1 dot=0 glow=off "
	   "line=step\n#annotate panel y kind=plot axis=y id=t\n",
    TmpT = "/tmp/csp_thin.csp",
    ok = file:write_file(TmpT, Thin),
    {ok, AT} = candyspeak:parse(TmpT),
    [GT] = candid:plots(AT),
    [GP] = candid:plots(A),
    expect("beam= dot= glow= line= set the beam",
	   maps:with([beam, dot, glow, step], GT) =:=
	   #{beam => 1, dot => 0, glow => false, step => true} andalso
	   maps:with([beam, dot, glow, step], GP) =:=
	   #{beam => 1.6, dot => 1.6 * 1.5, glow => true, step => false},
	   {maps:with([beam, dot, glow, step], GT),
	    maps:with([beam, dot, glow, step], GP)}),

    %% And the starting tick comes from the environment, with garbage refused
    %% rather than taken as zero -- a zero would be a tick with no wait in it.
    os:putenv("CANDID_PERIOD", "25"),
    P25 = candid:period(),
    os:putenv("CANDID_PERIOD", "fort"),
    Pbad = candid:period(),
    os:unsetenv("CANDID_PERIOD"),
    expect("CANDID_PERIOD sets the tick, nonsense does not",
	   P25 =:= 25 andalso Pbad =:= 100, {P25, Pbad}),

    %% The clip follows the glass unless told otherwise. Both ways round, since
    %% the default is the interesting part: a round face that paints into its
    %% own corners is a square picture behind a round bezel.
    expect("a round face clips, a square one does not",
	   maps:get(clip, G) =:= true andalso maps:get(clip, G2) =:= false,
	   {maps:get(clip, G), maps:get(clip, G2)}),
    expect("clip= overrides the glass both ways",
	   clip_of("shape=round clip=off") =:= false andalso
	   clip_of("shape=square clip=on") =:= true,
	   {clip_of("shape=round clip=off"), clip_of("shape=square clip=on")}),
    %% ...and a value nobody knows falls back to the glass rather than picking
    %% one: a silent guess here is a picture with a piece missing.
    expect("a clip nobody knows falls back to the glass",
	   clip_of("shape=round clip=sometimes") =:= true andalso
	   clip_of("shape=square clip=sometimes") =:= false,
	   {clip_of("shape=round clip=sometimes"),
	    clip_of("shape=square clip=sometimes")}).

%% The look: one reading of the generic keys for every kind. Each of these was
%% either plot-only or accepted and then ignored before.
look_check() ->
    Src = "#digital Lamp out 8\n"
	  "#digital Btn in 2\n"
	  "#analog  Temp:10 in 0\n"
	  "#analog  Level:8 out unsigned 1\n"
	  "#analog  Gone:8 out unsigned 2\n"
	  "#analog  Swing:10 out integer 3\n"
	  "#annotate panel Lamp color=amber label=\"Kök\"\n"
	  "#annotate panel Btn  color=\"#0f0\" kind=push\n"
	  "#annotate panel Temp kind=dial min=-200 max=0x3FF scale=0.1 "
	  "unit=\"°C\"\n"
	  "#annotate panel Level color=0x8040ff\n"
	  "#annotate panel Gone hidden\n",
    Tmp = "/tmp/csp_look.csp",
    ok = file:write_file(Tmp, Src),
    {ok, A} = candyspeak:parse(Tmp),
    L = candid:looks(A),
    Get = fun(N, K) -> maps:get(K, maps:get(N, L)) end,
    expect("color= names a lamp's colour, label= its label",
	   Get("Lamp", colour) =:= {"#fb2", "#251c0c"} andalso
	   Get("Lamp", label) =:= "K\x{f6}k",
	   {Get("Lamp", colour), Get("Lamp", label)}),
    expect("color= takes #rgb and 0xRRGGBB, and dims the unlit one",
	   Get("Btn", colour) =:= {"#00ff00", "rgb(0,36,0)"} andalso
	   element(1, Get("Level", colour)) =:= "#8040ff",
	   {Get("Btn", colour), Get("Level", colour)}),
    expect("min= may be negative and max= hex",
	   {Get("Temp", min), Get("Temp", max)} =:= {-200, 1023},
	   {Get("Temp", min), Get("Temp", max)}),
    expect("an analog that says integer swings both ways, one that does not "
	   "0..full",
	   {Get("Swing", min), Get("Swing", max)} =:= {-512, 511} andalso
	   {Get("Level", min), Get("Level", max)} =:= {0, 255},
	   {Get("Swing", min), Get("Swing", max)}),
    pullup_check(),
    keypad_check(),
    Eng = lists:flatten(candid:eng(215, maps:get("Temp", L))),
    expect("scale= and unit= on a dial, not only on a plot",
	   Eng =:= "215  21.500 \x{b0}C", Eng),
    expect("hidden alone hides, nothing else does",
	   Get("Gone", hidden) =:= true andalso Get("Lamp", hidden) =:= false,
	   {Get("Gone", hidden), Get("Lamp", hidden)}),
    expect("a colour nobody knows falls back to the default",
	   candid:colour("X", lamp, #{"color" => "mauve"}) =:=
	   candid:hue("X"), ok),

    %% ...and through the rendering: the hidden one has no row, and the lamp
    %% lights in the colour it was given rather than the one its name implies.
    flush(),
    P = track_panel(spawn(fun() -> candid:run(fake_ws, "panel", Tmp) end)),
    timer:sleep(?SETTLE),
    C = calls(),
    %% The code view's canvas draws the program, its #analog Gone with it;
    %% the panel is the rest.
    Pc = [X || X <- C, string:find(X, "Gone") =/= nomatch,
	       string:find(X, "\"canvas\"") =:= nomatch],
    expect("a hidden widget gets no row", Pc =:= [], Pc),
    expect("the label is what the row says",
	   [X || X <- C, string:find(X, "createTextNode K") =/= nomatch] =/= [],
	   [X || X <- C, string:find(X, "createTextNode") =/= nomatch]),
    P ! stop,
    timer:sleep(300),
    trace_check().

%% The logic trace: labelled rows, trace=off per signal, and `* trace=off' for
%% a panel that is only a GUI.
trace_check() ->
    Src = "#digital Lamp out 8\n#digital Quiet out 9\n#digital Btn in 2\n"
	  "#annotate panel Quiet trace=off\n"
	  "#annotate panel Lamp label=\"Front\"\n",
    Tmp = "/tmp/csp_trace.csp",
    ok = file:write_file(Tmp, Src),
    flush(),
    B0 = calls(),
    P = track_panel(spawn(fun() -> candid:run(fake_ws, "panel", Tmp) end)),
    timer:sleep(?SETTLE),
    C = calls() -- B0,
    P ! stop,
    timer:sleep(300),
    Labels = [X || X <- C, string:prefix(X, "ASYNC cast call [null,{ctx},110")
			       =/= nomatch],
    expect("the trace is labelled, and trace=off leaves a row out",
	   case Labels of
	       [L] -> string:find(L, "Front") =/= nomatch andalso
		      string:find(L, "Btn") =/= nomatch andalso
		      string:find(L, "Quiet") =:= nomatch;
	       _ -> false
	   end, Labels),

    Off = Src ++ "#annotate panel * trace=off\n",
    ok = file:write_file(Tmp, Off),
    {ok, AO} = candyspeak:parse(Tmp),
    expect("candyspeak accepts * as a target",
	   element(1, candyspeak:build(Tmp)) =:= ok, candyspeak:build(Tmp)),
    expect("a `*' key is a default every widget inherits",
	   lists:all(fun(#{trace := T}) -> T =:= false end,
		     maps:values(candid:looks(AO))), ok),
    flush(),
    B2 = calls(),
    P2 = track_panel(spawn(fun() -> candid:run(fake_ws, "panel", Tmp) end)),
    timer:sleep(?SETTLE),
    C2 = calls() -- B2,
    P2 ! stop,
    timer:sleep(300),
    %% One canvas: the code view's own, which the rungs are drawn on.
    Canvases = [X || X <- C2, string:find(X, "createElement canvas") =/= nomatch],
    expect("* trace=off: no trace canvas at all",
	   length(Canvases) =:= 1, length(Canvases)).

%% One plot, built from the annotation text under test.
clip_of(Opts) ->
    Src = "#analog c:10 in unsigned 0\n"
	  "#annotate panel c kind=plot axis=y id=g " ++ Opts ++ "\n",
    Tmp = "/tmp/csp_clip.csp",
    ok = file:write_file(Tmp, Src),
    {ok, A} = candyspeak:parse(Tmp),
    [G] = candid:plots(A),
    maps:get(clip, G).

%% Where a pixel 60 levels above the background ends up after 200 ticks.
decay(F, D) -> lists:foldl(fun(_, X) -> F(X) end, D, lists:seq(1, 200)).

%% A #field reads as an analog channel of the width its window has. WHO OWNS THE
%% VALUE decides whether the panel may drive it: a buffer with a transport is
%% filled by that transport, and the panel must not fight the wire.
field_check() ->
    Src = "#buffer Sock:4 in tcp 5555\n"
	  "#buffer Plain:4 in\n"
	  "#field  Sx:16 unsigned Sock[0..15]\n"
	  "#field  Wide Plain[0..11]\n"
	  "#field  Bit  Plain[9]\n",
    Tmp = "/tmp/csp_field.csp",
    ok = file:write_file(Tmp, Src),
    {ok, A} = candyspeak:parse(Tmp),
    W = candid:widgets(A),
    expect("a field on a socket is read-only, one on a plain buffer is not",
	   W =:= [{meter, "Sx", 16}, {slider, "Wide", 12}, {slider, "Bit", 1}],
	   W),

    %% The declared :width when there is one, else the window itself.
    expect("the width comes from the window when the field does not say",
	   [Wd || {_K, _N, Wd} <- W] =:= [16, 12, 1], W),

    %% A field fed from a socket, plotted. This is the whole point: the bytes
    %% arrive on tcp and the fields are the window onto them.
    Plot = "#buffer In:4 in tcp 5557\n"
	   "#field  Px:16 unsigned In[0..15]\n"
	   "#field  Py:16 integer In[16..31]\n"
	   "#annotate panel Px kind=plot axis=x id=scope\n"
	   "#annotate panel Py kind=plot axis=y id=scope color=cyan\n",
    Tmp2 = "/tmp/csp_field_plot.csp",
    ok = file:write_file(Tmp2, Plot),
    {ok, A2} = candyspeak:parse(Tmp2),
    expect("socket-fed fields become plot channels",
	   candid:widgets(A2) =:= [{plot, "Px", 16}, {plot, "Py", 16}],
	   candid:widgets(A2)),
    [G] = candid:plots(A2),
    X = maps:get(x, G),
    [Y] = maps:get(ys, G),
    %% ...and the SWING is the declared one. `Py' says `integer', so it is
    %% signed -- 0..65535 would draw the top half of the picture and clip
    %% everything below zero into the bottom edge.
    expect("an unsigned field swings 0..full, a signed one both ways",
	   {maps:get(min, X), maps:get(max, X)} =:= {0, 65535} andalso
	   {maps:get(min, Y), maps:get(max, Y)} =:= {-32768, 32767},
	   {maps:get(min, X), maps:get(max, X),
	    maps:get(min, Y), maps:get(max, Y)}),
    expect("color= names the beam", maps:get(colour, Y) =:= "#3dd",
	   maps:get(colour, Y)).

%% The plot canvas's event id, taken from the handler the panel built: the body
%% carries both the id and the channel name, so the test does not have to count
%% create_event calls in render order.
plot_event() ->
    [B | _] = [X || X <- calls(), string:find(X, "'xin='") =/= nomatch],
    "Wse.notify(" ++ Rest = string:find(B, "Wse.notify("),
    {Id, _} = string:to_integer(Rest),
    Id.

annotate_check() ->
    {ok, A} = candyspeak:parse("demo/home.csp"),
    W = candid:widgets(A),
    Kind = fun(N) -> case [K || {K, N2, _} <- W, N2 =:= N] of
			 [K] -> K; _ -> none end end,
    %% BathMotion is the push in home.csp -- motion is a pulse. The buttons are
    %% switches on purpose: a held mouse button is a mouse button not clicking
    %% anything else, so an armed house could not be poked at.
    expect("#annotate kind=push is honoured",
	   Kind("BathMotion") =:= push, Kind("BathMotion")),
    expect("#annotate kind=toggle is honoured too",
	   Kind("ArmButton") =:= toggle andalso
	   Kind("NightButton") =:= toggle,
	   {Kind("ArmButton"), Kind("NightButton")}),
    expect("an un-annotated digital in is a push",
	   Kind("FrontDoor") =:= push, Kind("FrontDoor")),
    expect("#annotate kind=action and kind=dial",
	   Kind("Siren") =:= action andalso Kind("IndoorTemp") =:= dial,
	   {Kind("Siren"), Kind("IndoorTemp")}),

    %% A kind the declaration cannot be is refused, not obeyed: a panel that
    %% renders a dial for a digital pin cannot drive the pin it is wired to.
    Bad = "#digital B in pullup 2\n#annotate panel B kind=dial\n",
    Tmp = "/tmp/csp_ann_bad.csp",
    ok = file:write_file(Tmp, Bad),
    {ok, A2} = candyspeak:parse(Tmp),
    {ok, Ad} = candyspeak:parse_text("#digital D[3] in pulldown 1..3\n#digital L[2] out 4,5\n",
                                     "/tmp/csp_darr.csp", []),
    expect("a digital array: a push or a lamp per element",
           candid:widgets(Ad) =:= [{push, "D[0]", 1}, {push, "D[1]", 1}, {push, "D[2]", 1},
                                   {lamp, "L[0]", 1}, {lamp, "L[1]", 1}],
           candid:widgets(Ad)),
    %% A simulation beside the program (X.sim.csp): csp gets --sim, and an
    %% input it writes is shown as the world's -- a lamp, not a button.
    ok = file:write_file("/tmp/csp_simp.csp", "#digital Open in 1\n#digital Go in 3\n"
                         "#digital Motor out 2\nMotor = Go && !Open\n"),
    ok = file:write_file("/tmp/csp_simp.sim.csp", "#variable P = 0\n"
                         "P = P + 1 ? Motor && P < 5\nOpen = P >= 5\n"),
    {ok, As} = candyspeak:parse("/tmp/csp_simp.csp"),
    Ws = candid:widgets(candid:driven(As, candid:sim_writes("/tmp/csp_simp.csp"))),
    expect("a simulated input is a lamp, the rest as declared; csp gets --sim",
           Ws =:= [{lamp, "Open", 1}, {push, "Go", 1}, {lamp, "Motor", 1}] andalso
           candid:csp_files("/tmp/csp_simp.csp") =:=
               ["--sim=/tmp/csp_simp.sim.csp", "/tmp/csp_simp.csp"] andalso
           candid:csp_files("/tmp/csp_simp.sim.csp") =:= ["/tmp/csp_simp.sim.csp"],
           Ws),
    %% The simulation's tab: after the objects, its own file read only, its
    %% rules numbered after the program's. The bar's sim group: off keeps it
    %% (not run, its inputs the hand's again), unload drops it.
    {ok, Ap} = candyspeak:parse("/tmp/csp_simp.csp", [sources]),
    Vp = csp_code:control(csp_code:new({?MODULE, ui}, where, {Ap, "/tmp/csp_simp.csp"}, #{},
                                       #{editor => true,
                                         sim => {"/tmp/csp_simp.sim.csp", true}}),
                          "ladder"),
    #{tabs := [_, Tp]} = Vp,
    #{ed := Ep} = csp_code:control(Vp, "tab=1"),
    expect("the simulation is a tab: its own file, read only, numbered after the program",
           {maps:get(name, Tp), [No || #{no := No} <- maps:get(rules, Tp)],
            maps:get(file, Ep), maps:get(access, Ep)}
           =:= {"sim", [2, 3], "/tmp/csp_simp.sim.csp", view},
           {maps:get(name, Tp), maps:get(rules, Tp), maps:get(file, Ep)}),
    _ = csp_code:refresh(csp_code:control(Vp, "tab=1"), #{"P" => 3, "Open" => 0}),
    Ps = lists:flatten(io_lib:format("~p", [get(painted)])),
    expect("the simulation's own values in its tab",
           string:str(Ps, "\"v_P\",\"3\"") > 0, Ps),
    %% Its rules run in every state, as csp runs them -- not only INIT and
    %% NORMAL as a loose rule of the program -- and it is lit by its own
    %% lines, not the program's.
    ok = file:write_file("/tmp/csp_simq.csp", "#digital Open in 1\n#digital Motor out 2\n"
                         "#states RUN\n#in INIT\n  State = RUN\n#end\nMotor = !Open\n"),
    ok = file:write_file("/tmp/csp_simq.sim.csp", "#variable P = 0\n"
                         "P = P + 1 ? Motor\nOpen = P >= 5\n"),
    {ok, Aq} = candyspeak:parse("/tmp/csp_simq.csp", [sources]),
    Vq0 = csp_code:control(csp_code:new({?MODULE, ui}, where, {Aq, "/tmp/csp_simq.csp"}, #{},
                                        #{editor => true,
                                          sim => {"/tmp/csp_simq.sim.csp", true}}),
                           "ladder"),
    Vq1 = csp_code:refresh(csp_code:control(Vq0, "tab=1"),
                           #{"State" => 3, "Motor" => 1, "P" => 2, "Open" => 0}),
    Vq = csp_code:fired(Vq1, [{"", "/tmp/csp_simq.sim.csp", 2}]),
    Lq = csp_code:lights(Vq),
    expect("the simulation lit in the program's own state: in force, fired, "
           "nothing of the program's lines",
           {Lq(2, row), Lq(2, coil), Lq(7, row)} =:= {on, both, none},
           {Lq(2, row), Lq(2, coil), Lq(7, row)}),
    Sp = "/tmp/csp_simp.csp",
    put(candid_sims, #{}),
    R1 = candid:sim(Sp),
    new = candid:sim_bar(Sp, "toggle"),
    R2 = {candid:sim(Sp), candid:csp_files(Sp), candid:sim_writes(Sp)},
    new = candid:sim_bar(Sp, "unload"),
    R3 = {candid:sim(Sp), candid:csp_files(Sp)},
    new = candid:sim_bar(Sp, "load=csp_simp.sim.csp"),
    R4 = candid:sim(Sp),
    erase(candid_sims),
    expect("sim off: still loaded, not run, its inputs the hand's; unloaded: the "
           "file beside not taken again; load: by name next to the program",
           {R1, R2, R3, R4} =:=
               {{"/tmp/csp_simp.sim.csp", true},
                {{"/tmp/csp_simp.sim.csp", false}, [Sp], []},
                {none, [Sp]},
                {"/tmp/csp_simp.sim.csp", true}},
           {R1, R2, R3, R4}),
    %% The editor opens what it cannot draw as a rung: a pin range on a
    %% plain #digital, a pack.
    ok = file:write_file("/tmp/csp_ed_odd.csp",
                         "#digital L[6] out 11..16\n#variable F:8 = 0\n"
                         "#variable A:3 = 5\n#variable B:5 = 1\nF <<= A:3 B:5 ? 1\n"),
    {ok, Eo} = caned_ui:open("/tmp/csp_ed_odd.csp", edit),
    So = lists:flatten(caned_ui:plain(Eo, 20, 100)),
    expect("the editor shows a pin range and a pack as they are written",
           string:find(So, "11..16") =/= nomatch andalso
           string:find(So, "F <<= A:3 B:5 ? 1") =/= nomatch, So),
    %% An array of buttons or lamps is one row of cells; offset= leaves
    %% gaps first so arrays stand in columns. The simulation's own pins are
    %% the world's buttons beside the program's.
    ok = file:write_file("/tmp/csp_strip.csp",
                         "#digital U[3] in 1..3\n#digital D[3] in 4..6\n"
                         "#digital L[4] out 7..10\n#analog A[2] in 0,1\n"
                         "#annotate panel D offset=1 label=\"down\"\n"),
    ok = file:write_file("/tmp/csp_strip.sim.csp",
                         "#digital Jam in 90\n#annotate panel Jam kind=toggle\n"),
    put(candid_sims, #{}),
    {ok, Ast0} = candyspeak:parse("/tmp/csp_strip.csp"),
    Rs = candid:rows(Ast0 ++ candid:sim_own("/tmp/csp_strip.csp")),
    erase(candid_sims),
    Shape2 = [case X of
                  {strip, #{label := Lb, cells := Cs}} ->
                      {Lb, [case C of gap -> gap; {{K, _, _}, _} -> K end || C <- Cs]};
                  {{K, N, _}, _} -> {K, N}
              end || X <- Rs],
    expect("arrays of buttons and lamps are rows of cells, offset= a gap first; "
           "other arrays one row each; the simulation's own button last",
           Shape2 =:= [{"U", [push, push, push]}, {"down", [gap, push, push, push]},
                       {"L", [lamp, lamp, lamp, lamp]},
                       {slider, "A[0]"}, {slider, "A[1]"}, {toggle, "Jam"}],
           Shape2),
    %% A program read off a node: /list names a #local by its number, `$1',
    %% for the image keeps no local's name.
    ok = file:write_file("/tmp/csp_node_locals.csp",
                         "#module P\n  #variable In = 3\n  #variable Out = 0\n"
                         "  #local $1:32 integer\n  #in NORMAL\n    $1=In*2\n"
                         "    Out=$1+1\n  #end\n#end\n#P p0\n"),
    {ok, Al} = candyspeak:parse("/tmp/csp_node_locals.csp", [sources]),
    Vl = csp_code:new({?MODULE, ui}, where, {Al, "/tmp/csp_node_locals.csp"}, #{}, #{}),
    expect("a program read off a node, its locals by number, parses and has its tabs",
           [maps:get(name, T) || T <- maps:get(tabs, Vl)] =:= ["main", "p0"],
           maps:get(tabs, Vl)),
    expect("an impossible kind is refused, derived kind stands",
	   [K || {K, "B", _} <- candid:widgets(A2)] =:= [push],
	   candid:widgets(A2)),

    %% and candyspeak itself catches a target that does not exist
    Typo = "#digital Led out 8\n#annotate panel Lde kind=push\n",
    Tmp2 = "/tmp/csp_ann_typo.csp",
    ok = file:write_file(Tmp2, Typo),
    expect("build rejects an annotation naming nothing",
	   case candyspeak:build(Tmp2) of
	       {error, {annotate_unknown_target, _, "Lde", _}} -> true;
	       _ -> false
	   end, candyspeak:build(Tmp2)).

%% What the translator models beyond plain signals: #local formulas, input
%% buffers, frozen #params, and stores that wrap at the declared width.
varp_model_check() ->
    Gen = fun(Name, Src, Opts) ->
		  Tmp = "/tmp/csp_varp_" ++ Name ++ ".csp",
		  ok = file:write_file(Tmp, Src),
		  {ok, Io} = candyspeak_varp:translate(Tmp, Opts),
		  {Tmp, lists:flatten(Io)}
	  end,
    Has = fun(T, S) -> string:find(T, S) =/= nomatch end,

    {_, T1} = Gen("local",
		  "#digital A in 2\n#digital L out 8\n#variable Prev:1 = 0\n"
		  "#local Edge:1 = A && !Prev\nPrev = A\nL = 1 ? Edge\n", []),
    expect("a #local is a macro, and a rule reading it is translated",
	   Has(T1, "define Edge() ") andalso Has(T1, "? Edge()") andalso
	   not Has(T1, "u_free"), T1),

    {_, T2} = Gen("buffer",
		  "#digital L out 8\n#buffer F:8 in can 0x10\n#param Pos = 1\n"
		  "#local B:1 = (F[Pos] & 0x40) != 0\nL = 1 ? F.rx && B\n", []),
    expect("an input buffer is free bytes and .rx; a byte index is a choice",
	   Has(T2, "F_b7:8") andalso Has(T2, "F_rx:1") andalso
	   Has(T2, "(Pos) == 7 ? F_b7") andalso not Has(T2, "u_free"), T2),

    {_, T3} = Gen("param", "#param P:8 unsigned = 3\n#digital L out 8\n"
		  "#constant K = 5\nL = 1 ? P == K\n", []),
    expect("a #param is frozen, a #constant is a define",
	   Has(T3, "next  next(P) == P;") andalso
	   not Has(T3, "define P ") andalso Has(T3, "define K 5;"), T3),
    {_, T4} = Gen("param", "#param P:8 unsigned = 3\n#digital L out 8\n"
		  "#constant K = 5\nL = 1 ? P == K\n", [{params, fixed}]),
    expect("{params, fixed} makes a #param its declared number",
	   Has(T4, "define P 3;") andalso not Has(T4, "next(P)"), T4),

    %% An `in' member bound to a number holds two: its declared one and the
    %% bound one. Bound to its declared one, or not bound and not written, it
    %% is a number -- not a state to multiply by, not a free input.
    {_, T6} = Gen("cvals",
		  "#variable In float = 0.0\n"
		  "#module M\n  #variable K float in = 1.0\n"
		  "  #variable R float in = 250.0\n  #variable U float in = 0.5\n"
		  "  #variable Y float out = 0.0\n  #in NORMAL\n"
		  "    Y = clip(K * In / R + U, -1.0, 1.0)\n  #end\n"
		  "  #variable Z float out = 0.0\n  Z = K * In\n#end\n"
		  "#M m K=0.3 R=250.0\n", []),
    expect("a member with one number is it, one with two splits a product",
	   Has(T6, "(m_K == 0.3000030517578125) ? ((0.3000030517578125) * (In))"
	       " : ((1.0) * (In))") andalso
	   Has(T6, " / (250.0)") andalso Has(T6, " + (0.5)") andalso
	   not Has(T6, "m_U"), T6),
    expect("outside INIT a bound member is the bound number",
	   Has(T6, "implies (next(m_Y) == ((((((250.0) == 0) ? 0.0 : "
	       "wrap(((0.3000030517578125) * (In))"), T6),

    %% varp compares exactly, so an unwrapped `next(N) == N + 1' has no
    %% successor at 255 and every path through it is cut off: varp's wrap(E, T).
    {Tmp5, T5} = Gen("wrap", "#variable N:8 unsigned = 255\n"
		     "#variable S:8 integer = 127\nN = N + 1\nS = S + 1\n", []),
    expect("a store wraps at the declared width",
	   Has(T5, "wrap((N) + (1), 8/unsigned)") andalso
	   Has(T5, "wrap((S) + (1), 8/signed)"), T5),
    case os:find_executable("varp") of
	false -> io:format("skip  varp run (no varp on PATH)~n");
	Varp ->
	    V5 = filename:rootname(Tmp5) ++ ".varp",
	    ok = file:write_file(V5, T5),
	    Out = os:cmd(Varp ++ " bmc --runs --k-min 2 --k-max 2"
			 " --trace false " ++ V5 ++ " 2>&1 | tail -1"),
	    expect("a counter at 255 still has a next step",
		   Has(Out, "% 1"), Out)
    end,

    %% arrays are one name per element; a shift by a variable of few values,
    %% ~ and a % of a value that may be negative are translated
    {_, Ta} = Gen("arrays",
		  "#digital U[3] in 1..3\n#digital L out 8\n#variable F:2 = 0\n"
		  "#variable B = 0\n#variable M = 0\n#variable P = -20\n"
		  "#variable R = 0\nL = U[2] || U\nB = 1 << F\n"
		  "M = 0x3F & ~((2 << F) - 1)\nR = P % 100\nP = P + 7\n", []),
    expect("arrays, a shift by F:2, ~ and a signed % are all translated",
	   Has(Ta, "U_0:1, U_1:1, U_2:1") andalso Has(Ta, "(U_2) != 0") andalso
	   Has(Ta, "(F) == 0 ?") andalso Has(Ta, "wrap(-(P), 32/unsigned)") andalso
	   not Has(Ta, "u_free"), Ta).

%% `{sim, File}': the simulation beside the program is its world. What it
%% writes of the program's inputs follows it; its rules run in every state.
%% `!Seen || At' is false in a world where At can drop, and true in one where
%% the car only climbs.
varp_world_check(Sh) ->
    P = "/tmp/csp_varp_world.csp", S = "/tmp/csp_varp_world.sim.csp",
    ok = file:write_file(P, "#digital At in 1\n#digital Motor out 2\n"
			 "#variable Seen:1 = 0\n#states RUN\n"
			 "#in INIT\n  State = RUN\n#end\n"
			 "#in RUN\n  Motor = !At\n  Seen = 1 ? At\n#end\n"
			 "#annotate varp invariant \"!Seen || At\"\n"),
    ok = file:write_file(S, "#variable Pos = 0\n"
			 "Pos = min(Pos + 1, 10) ? Motor\nAt = Pos >= 3\n"),
    {ok, M0} = candyspeak_varp:model(P, []),
    {ok, M1} = candyspeak_varp:model(P, [{sim, S}]),
    T1 = lists:flatten(maps:get(text, M1)),
    expect("with the world, At is no longer an input and the header says so",
	   lists:member("At", maps:get(inputs, M0)) andalso
	   not lists:member("At", maps:get(inputs, M1)) andalso
	   string:find(T1, "// WORLD: csp_varp_world.sim.csp") =/= nomatch, T1),
    expect("the world's rules run in every state, not only INIT and NORMAL",
	   string:find(T1, "(St == INIT or St == NORMAL) and (Motor") =:= nomatch,
	   T1),
    Inv = "--property csp_varp_world_invariant",
    R0 = candyspeak_varp:prove(M0, Inv, 6, 30, Sh),
    expect("without the world At may drop: a trace", element(1, R0) =:= found, R0),
    R1 = candyspeak_varp:prove(M1, Inv, 6, 30, Sh),
    expect("in the world the car only climbs: proved", element(1, R1) =:= proved, R1),
    Q = csp_solve:parse("invariant !Seen || At\n"),
    Nil = fun(_) -> ok end, Nil2 = fun(_, _) -> ok end,
    [{_, _, _, C0, A0, _}] = csp_solve:run(P, Q, {6, 30}, Nil, Nil2, none),
    [{_, _, _, C1, A1, _}] = csp_solve:run(P, Q, {6, 30}, Nil, Nil2, S),
    expect("the solver's pane: broken alone, holds in the world it names",
	   C0 =:= "bad" andalso C1 =:= "ok" andalso
	   string:find(A1, "-- in csp_varp_world.sim.csp") =/= nomatch andalso
	   string:find(A0, "-- in") =:= nomatch, {C0, A0, C1, A1}),
    %% #annotate varp dt: a box on a belt, a sensor that sees 50 mm of it.
    %% Any cycle time and one long cycle carries it past unseen; 10..20 ms and
    %% it is caught, by induction -- with INIT always leaving for WAIT, NORMAL
    %% is no state the lemma lets it start in.
    Belt = "/tmp/csp_varp_belt.csp", BeltS = "/tmp/csp_varp_belt.sim.csp",
    BeltSrc = "#digital Start in 1\n#digital Sens in 2\n#digital Motor out 3\n"
	"#states WAIT RUN STOP\n#in INIT\n  State = WAIT\n#end\n"
	"#in WAIT\n  State = RUN ? Start\n#end\n#in RUN\n  State = STOP ? Sens\n#end\n"
	"#in WAIT RUN STOP\n  Motor = State == RUN\n#end\n"
	"#annotate varp invariant \"Pos <= 2100\"\n",
    ok = file:write_file(BeltS, "#timer Clk 1000 = 1\n#variable Pos:13 = 0\nClk = 1\n"
			 "Pos = Pos + elapsed(Clk) ? Motor && Pos < 5000\n"
			 "Sens = Pos >= 2000 && Pos <= 2050\n"),
    BeltInv = "--property csp_varp_belt_invariant",
    ok = file:write_file(Belt, BeltSrc),
    {ok, Mf} = candyspeak_varp:model(Belt, [{sim, BeltS}]),
    Rf = candyspeak_varp:prove(Mf, BeltInv, 12, 30, Sh),
    ok = file:write_file(Belt, BeltSrc ++ "#annotate varp dt max=20 min=10\n"),
    {ok, Md} = candyspeak_varp:model(Belt, [{sim, BeltS}]),
    Rd = candyspeak_varp:prove(Md, BeltInv, 12, 30, Sh),
    expect("any cycle time: the box slides past the sensor; 10..20 ms: proved",
	   element(1, Rf) =:= found andalso element(1, Rd) =:= proved andalso
	   string:find(lists:flatten(maps:get(text, Md)), "assume u_dt <= 20;") =/= nomatch,
	   {Rf, Rd}),
    Eb = candyspeak_varp:model(P, [{sim, P}]),
    expect("a simulation may not declare the program's names",
	   element(1, Eb) =:= error andalso
	   element(1, element(2, Eb)) =:= sim_declares, Eb),
    %% A fault on a switch the world writes: the world writes Closed.true, the
    %% program reads Closed through the fault. One switch stuck at 1 and the
    %% motor runs with the door open; two, both needed, and one fault cannot.
    Door = "/tmp/csp_varp_door.csp", DoorS = "/tmp/csp_varp_door.sim.csp",
    Dsrc = fun(Two) ->
		   "#digital Go in 1\n#digital OpenBtn in 5\n#digital Closed in 2\n"
		       "#digital Closed2 in 6\n#digital Motor out 3\n#digital Door out 4\n"
		       "Motor = Go && Closed && " ++ [ "Closed2 && " || Two] ++
		       "!OpenBtn && !Door\nDoor = OpenBtn && !Go\n"
		       "#annotate varp invariant \"!Motor || DoorPos == 0\"\n"
		       "#annotate varp Closed stuck0\n#annotate varp Closed stuck1\n"
		       "#annotate varp Closed2 stuck1\n"
	   end,
    ok = file:write_file(DoorS, "#variable DoorPos = 0\n"
			 "DoorPos = min(DoorPos + 1, 3) ? Door\n"
			 "DoorPos = max(DoorPos - 1, 0) ? !Door\n"
			 "Closed = DoorPos == 0\nClosed2 = DoorPos == 0\n"),
    DoorInv = "--property csp_varp_door_invariant",
    ok = file:write_file(Door, Dsrc(false)),
    {ok, Mo} = candyspeak_varp:model(Door, [{sim, DoorS}]),
    Ro = candyspeak_varp:prove(Mo, DoorInv, 8, 30, Sh),
    ok = file:write_file(Door, Dsrc(true)),
    {ok, Mt} = candyspeak_varp:model(Door, [{sim, DoorS}]),
    Rt = candyspeak_varp:prove(Mt, DoorInv, 8, 30, Sh),
    To = lists:flatten(maps:get(text, Mo)),
    expect("faults on a switch the world writes: one switch broken, two proved",
	   element(1, Ro) =:= found andalso element(1, Rt) =:= proved andalso
	   string:find(To, "Closed_true") =/= nomatch, {Ro, Rt}),
    %% The same annotations as keys beside the input: a click is /fault to
    %% csp, and csp's {faults,...} line lights them.
    ok = file:write_file(Door, Dsrc(false) ++ "#annotate varp Closed invert delay=2\n"),
    {ok, DAst} = candyspeak:parse(Door),
    Besides = [{N, [{Fn, maps:get(label, Fl)} || {{_, Fn, _}, Fl} <- Fs]}
	       || {beside, {{_, N, _}, _}, Fs} <- candid:rows(DAst ++ candid:fault_keys(DAst))],
    expect("a fault's key in its input's row, after it, named by its mode",
	   Besides =:= [{"Closed", [{"Closed:stuck0", "stuck0"}, {"Closed:stuck1", "stuck1"},
				    {"Closed:invert", "invert"}, {"Closed:delay:2", "delay=2"}]},
			   {"Closed2", [{"Closed2:stuck1", "stuck1"}]}],
	   Besides),
    Lit = candid:fault_vals([{"Closed", ["stuck1", "delay=2"], 1}],
			    #{"Closed:stuck0" => 1, "Closed2:stuck1" => 0, "Closed" => 1}),
    expect("csp's faults line: on lit, the one gone out",
	   lists:sort(Lit) =:= [{"Closed:delay:2", 1}, {"Closed:stuck0", 0},
				{"Closed:stuck1", 1}], Lit),
    candid:fault_click(self(), "Closed:delay:2", 0),
    candid:fault_click(self(), "Closed:stuck1", 1),
    Sent = [receive {raw, L} -> L after 100 -> none end || _ <- [1, 2]],
    expect("a click: /fault X mode=N on, /fault X off mode when lit",
	   Sent =:= ["/fault Closed delay=2", "/fault Closed off stuck1"], Sent),
    %% csp itself: the key's command breaks the switch, the line says so
    Csp = csp_exe(),
    Out = os:cmd("printf '/pause\\n/fault Closed stuck1\\n/step 1\\n/fault\\n/quit\\n' | "
		 ++ Csp ++ " -i -c 0 -Q -L erlang --no-eeprom --sim=" ++ DoorS ++ " "
		 ++ Door ++ " 2>&1"),
    expect("csp: /fault from the key, and the faults line back",
	   string:find(Out, "{faults,") =/= nomatch andalso
	   string:find(Out, "{\"Closed\",[\"stuck1\"]") =/= nomatch, Out),
    ok = file:write_file(Door, Dsrc(false)).

%% `#annotate varp <kind> "candyspeak expression"': parsed by candyspeak,
%% translated as a guard, and an error when the model cannot say it.
varp_prop_check() ->
    Light = "#digital Red out 1\n#digital Yellow out 2\n#digital Green out 3\n"
	"#digital Go in 4\n#variable Phase:2 unsigned = 0\n"
	"Phase = (Phase + 1) % 3 ? Go\n"
	"Red = Phase == 0\nYellow = Phase == 1\nGreen = Phase == 2\n",
    Tr = fun(Name, Anns) ->
		 Tmp = "/tmp/csp_varp_" ++ Name ++ ".csp",
		 ok = file:write_file(Tmp, Light ++ Anns),
		 {Tmp, candyspeak_varp:translate(Tmp)}
	 end,
    Has = fun(T, S) -> string:find(T, S) =/= nomatch end,

    {Tmp, {ok, Io}} =
	Tr("prop", "#annotate varp invariant \"(Red+Yellow+Green) <= 1\"\n"
	   "#annotate varp invariant \"Phase != 3\"\n"
	   "#annotate varp assume \"Go\"\n"
	   "#annotate varp reach \"Green && Phase == 0\"\n"),
    T = lists:flatten(Io),
    expect("invariants are conjoined with FAILSAFE, each line noted",
	   Has(T, "invariant St != FAILSAFE\n        and (") andalso
	   Has(T, "and ((Phase) != (3));") andalso
	   Has(T, "// line 11: Phase != 3"), T),
    expect("assume and reach are their own items",
	   Has(T, "assume    (Go) != 0;") andalso
	   Has(T, "reach     u_seen == 1 and (((u_p_Green) != 0) and "
	       "((u_p_Phase) == (0)));"), T),
    %% A goal on the program's State: its variable is St, its names defined.
    Sf = "/tmp/csp_varp_state.csp",
    ok = file:write_file(Sf, "#states RUN STOP\n#digital Go in 1\n"
			 "#in NORMAL\nState = RUN ? Go\n#end\n"),
    {ok, #{text := St0}} = candyspeak_varp:model(Sf, [{reach, "State == RUN"},
						     {params, fixed}]),
    St = lists:flatten(St0),
    expect("a goal on State reads St, as the cycle reads it",
	   Has(St, "reach     u_seen == 1 and ((u_p_St) == (RUN));") andalso
	   Has(St, "next  next(u_p_St) == St;") andalso
	   Has(St, "define RUN 3;"), St),
    case os:find_executable("varp") of
	false -> io:format("skip  varp run (no varp on PATH)~n");
	Varp ->
	    V = filename:rootname(Tmp) ++ ".varp",
	    ok = file:write_file(V, T),
	    Ind = os:cmd(Varp ++ " bmc --induction " ++ V ++ " 2>&1 | tail -1"),
	    expect("the invariant is proved", Has(Ind, "% TRUE"), Ind),
	    Re = os:cmd(Varp ++ " bmc --k-max 6 --trace false --property "
			"csp_varp_prop_reach " ++ V ++ " 2>&1 | tail -2"),
	    expect("reach finds green with the phase wrapped, in the cycle "
		   "that reads it",
		   Has(Re, "counterexample at k=4"), Re)
    end,

    Err = fun(Name, Ann) -> element(2, Tr(Name, "#annotate varp " ++ Ann ++ "\n")) end,
    E1 = Err("e1", "invariant \"Red + Blue <= 1\""),
    expect("a name the model lacks is an error, with the line",
	   E1 =:= {error, {varp_annotate, "10", "invariant",
			   {not_modelled, "Red + Blue <= 1", ["Blue"]}}}, E1),
    E2 = Err("e2", "never \"Red\""),
    expect("an unknown kind is an error",
	   E2 =:= {error, {varp_annotate, "10", "never", unknown_kind}}, E2),
    E3 = Err("e3", "invariant \"Red Yellow\""),
    expect("a syntax error in the string is reported at the annotation",
	   element(1, element(2, E3)) =:= varp_annotate andalso
	   element(2, element(2, E3)) =:= "10", E3),
    E4 = Err("e4", "reach \"Red\"\n#annotate varp reach \"Green\""),
    expect("one reach at most",
	   E4 =:= {error, {varp_annotate, "11", "reach", more_than_one}}, E4).

%% The code view: rules numbered as csp numbers them, conditions evaluated
%% from the dump, and csp's own word on which rules fired.
code_view_check() ->
    %% A #timer with a #param period compiles to a rule at its declaration,
    %% so cpx_rotate's eleven written rules are thirteen (csp -P agrees).
    {ok, Rot} = candyspeak:parse(tree("examples/cpx_rotate.csp")),
    Nos = [N || #{no := N} <- csp_code:rules(Rot)],
    expect("rules numbered as csp numbers them", Nos =:= lists:seq(1, 13), Nos),
    {ok, Add} = candyspeak:parse(tree("examples/adder3.csp")),
    Tabs = csp_code:tabs(Add),
    %% Numbered as /list numbers them: the module's two where it is
    %% written, then each object line's start values and State=NORMAL, then
    %% main's own three.
    expect("a tab per object, after main, each with its module's rules",
	   [maps:get(name, T) || T <- Tabs] =:= ["main", "a0", "a1", "a2"] andalso
	   [N || #{no := N} <- maps:get(rules, lists:nth(2, Tabs))] =:= [1, 2]
	   andalso [N || #{no := N} <- maps:get(rules, hd(Tabs))]
	   =:= lists:seq(3, 11), Tabs),
    %% A module's analog is a widget per object, named as csp dumps it.
    {ok, Cpx} = candyspeak:parse(tree("examples/cpx_m.csp")),
    Pix = [N || {pixel, N, _} <- candid:widgets(Cpx)],
    expect("a pixel declared in a module is one per object",
	   Pix =:= ["p" ++ integer_to_list(I) ++ ".P" || I <- lists:seq(0, 9)],
	   Pix),

    Src = "#digital Go in 4\n#variable Phase:2 unsigned = 0\n"
	"#variable Red:1 = 0\n#variable S:8 integer = 0\n#timer T 100\n"
	"#local Odd:1 = Phase == 1\n"
	"Phase = (Phase + 1) % 3 ? Go\n"
	"Red = Phase == 0\n"
	"Red = 0 ? Odd\n",
    F = "/tmp/csp_code_check.csp",
    ok = file:write_file(F, Src),
    {ok, A} = candyspeak:parse(F),
    E = candyspeak_eval:env(A),
    Ev = fun(Txt, Vals) ->
		 {ok, [{define, _, _, X}]} = candyspeak_parse:parse(
					       element(2, candyspeak_scan:string(
							    "#define P_ " ++ Txt ++ "\n"))),
		 candyspeak_eval:eval(X, Vals, E)
	 end,
    expect("a local is its formula over the dump",
	   Ev("Odd", #{"Phase" => 1}) =:= 1 andalso
	   Ev("Odd", #{"Phase" => 2}) =:= 0, nomatch),
    expect("a signed variable reads sign-extended",
	   Ev("S < 0", #{"S" => 16#FF}) =:= 1, Ev("S < 0", #{"S" => 16#FF})),
    %% A float program's values are floats (pilot's Pid gains): shown, not
    %% integer_to_list'd -- that took the whole panel down.
    expect("a float shows as a number, an integer as one, unknown as ?",
	   {csp_code:show(0.0), csp_code:show(0.3), csp_code:show(-1.25),
	    csp_code:show(7), csp_code:show(unknown)} =:=
	       {"0.0", "0.3", "-1.25", "7", "?"},
	   {csp_code:show(0.0), csp_code:show(0.3)}),
    expect("false && unknown is false, true && unknown unknown",
	   Ev("!Go && elapsed(T) > 5", #{"Go" => 1}) =:= 0 andalso
	   Ev("Go && elapsed(T) > 5", #{"Go" => 1}) =:= unknown, nomatch),

    %% --fired, through csp_link. Paused with Go set: as on a board the rules
    %% read it the cycle after it was sampled, so the SECOND step fires
    %% Phase's rule (line 7) and `Red = Phase == 0' (8); `Red = 0 ? Odd' (9)
    %% does not, Phase was 0.
    flush(),
    {ok, L} = csp_link:open(csp_exe(), [F]), track(L),
    timer:sleep(200),
    csp_link:pause(L),
    timer:sleep(100),
    csp_link:set(L, "Go", 1),
    timer:sleep(100),
    flush(),
    csp_link:step(L),
    timer:sleep(150),
    csp_link:step(L),
    timer:sleep(300),
    Fired = last_fired(undefined),
    csp_link:close(L),
    timer:sleep(250),
    expect("csp says which rules fired, by file and line",
	   Fired =:= [{"", F, 7}, {"", F, 8}], Fired),

    %% A module's rule fires once per instance, and says which.
    flush(),
    {ok, L2} = csp_link:open(csp_exe(), [tree("examples/adder3.csp")]),
    track(L2),
    timer:sleep(300),
    csp_link:tick(L2),
    timer:sleep(300),
    Fired2 = last_fired([]),
    csp_link:close(L2),
    timer:sleep(250),
    expect("a module's rule is reported per object",
	   lists:member({"a1", tree("examples/adder3.csp"), 8}, Fired2) andalso
	   lists:member({"", tree("examples/adder3.csp"), 23}, Fired2), Fired2),

    %% A contact in an object's tab is named as it is outside it.
    Mod = "#module M\n  #variable X:1 unsigned in\n"
	"  #variable Y:1 unsigned out\n  Y = 1 ? X && Go\n#end\n"
	"#digital Go in 4\n#variable N:4 = 0\n#M m0 X=Go\n"
	"N = 0 ? N > 2 || Go\n",
    Fm = "/tmp/csp_code_marks.csp",
    ok = file:write_file(Fm, Mod),
    {ok, Am} = candyspeak:parse(Fm),
    Vm = #{tabs => csp_code:tabs(Am)},
    Mx = csp_code:contact_of(Vm, 1, "k1_0"),
    %% An object's line in main's flow; opened, its rules follow in place,
    %% their ids its own, a contact named as in its tab.
    Vo = Vm#{tab => 0, open => []},
    Shut = csp_code:items(Vo),
    Opened = csp_code:items(Vo#{open => ["m0"]}),
    Lo = csp_ladder:layout(Opened, ladder, #{cw => 8, ch => 16}),
    [{Ox, Oy}] = [{X, Y} || {txt, "ob_m0", _, X, Y, _, _}
			      <- tuple_to_list(maps:get(pieces, Lo))],
    [{Kx, Ky}] = [{X + W div 2, Y + H div 2}
		  || {box, "m0/k1_0", _, X, Y, W, H, _, _, _}
			 <- tuple_to_list(maps:get(pieces, Lo))],
    expect("an object's line opens in place, its contacts its own",
	   [O || {obj, O, "M", _, false, []} <- Shut] =:= ["m0"] andalso
	       [N || {in, "m0", 1, #{no := N}, [{none, []}]} <- Opened] =:= [1]
	       andalso csp_ladder:hit(Lo, Ox + 4, Oy + 4) =:= "obj=m0"
	       andalso csp_ladder:hit(Lo, Kx, Ky) =:= "ct=m0/k1_0"
	       andalso csp_code:contact_of(Vm, 0, "m0/k1_0") =:= Mx,
	   {Shut, Opened}),
    %% main's rule is 4: the module's is 1, m0's line two (X=Go and its State)
    Mn = csp_code:contact_of(Vm, 0, "k4_0"),
    expect("a clicked contact is found by its name as main has it",
	   {candyspeak_eval:text(Mx), candyspeak_eval:text(Mn)} =:= {"m0.X", "N > 2"},
	   {candyspeak_eval:text(Mx), candyspeak_eval:text(Mn)}),
    model_check().

%% prove/5: no trace, and then whether there never is one. Yellow' && Green'
%% is ruled out by the rules alone (0-induction); B' is 1 only one step after
%% A, which is 0 after the first step -- 1-induction, until the lemmas:
%% A is written only the constant 0, so the model assumes A == 0, and then
%% B too, and B' closes at 0; N and M count in step, so N == 3 && M == 5
%% never happens, but only a run of 16 shows it.
prove_check(Sh) ->
    F = "/tmp/csp_varp_prove.csp",
    ok = file:write_file(F, "#digital B1 in 2\n#digital B2 in 3\n"
			 "#digital B3 in 4\n#variable Yellow:1 = 0\n"
			 "#variable Green:1 = 0\n#variable A:1 = 0\n"
			 "#variable B:1 = 0\n#variable N:4 = 0\n"
			 "#variable M:4 = 0\n"
			 "Yellow = B1 + B2 + B3 == 1\n"
			 "Green = B1 && B2 && B3\n"
			 "A = 0\nB = A\nN = N + 1\nM = M + 1\n"),
    Ask = fun(G) ->
		  {ok, M} = candyspeak_varp:model(F, [{reach, G}]),
		  candyspeak_varp:prove(M, "--property " ++ maps:get(name, M) ++
					    "_reach", 10, 30, Sh)
	  end,
    %% X' is what a cycle leaves: no cycle can leave both on
    R0 = Ask("Yellow' && Green'"),
    expect("prove: Yellow' && Green' never, by the rules alone",
	   R0 =:= {proved, 0}, R0),
    %% X is what it reads, which one cycle before left
    R0r = Ask("Yellow && Green"),
    expect("prove: Yellow && Green never read, one step more",
	   R0r =:= {proved, 1}, R0r),
    R1 = Ask("B'"),
    expect("prove: B' never, by the lemma A == 0 and so B == 0",
	   R1 =:= {proved, 0}, R1),
    Ru = Ask("N == 3 && M == 5"),
    expect("prove: not within 10, not proved either", element(1, Ru) =:= none,
	   Ru),
    Rf = Ask("Yellow' && B1"),
    expect("prove: a goal that is reached has its trace",
	   element(1, Rf) =:= found andalso element(2, Rf) =:= 1, Rf),
    %% One hand on the keys: with the count assumed, two at once never is.
    {ok, Src} = file:read_file(F),
    Fa = "/tmp/csp_varp_prove_card.csp",
    ok = file:write_file(Fa, [Src, "#annotate varp assume \"[LTE 1](B1, B2, B3)\"\n"]),
    {ok, Ma} = candyspeak_varp:model(Fa, [{reach, "B1 && B2"}]),
    Rc = candyspeak_varp:prove(Ma, "--property " ++ maps:get(name, Ma) ++ "_reach",
			       10, 30, Sh),
    expect("prove: [LTE 1](B1, B2, B3) assumed, B1 && B2 never",
	   Rc =:= {proved, 0}, Rc),
    {ok, Mb} = candyspeak_varp:model(F, [{reach, "B1 && B2"}]),
    Rb = candyspeak_varp:prove(Mb, "--property " ++ maps:get(name, Mb) ++ "_reach",
			       10, 30, Sh),
    expect("...and without it, both at once is a run", element(1, Rb) =:= found, Rb),
    ok = file:write_file(Fa, [Src, "#annotate varp assume \"[LTE 1](B1, Nope)\"\n"]),
    Rn = candyspeak_varp:model(Fa, []),
    expect("a count over a name the model lacks is an error",
	   element(1, Rn) =:= error, Rn),
    %% A keypad that reports one key at a time: `inputs' says how they move.
    Inp = fun(Line, Goal) ->
		  ok = file:write_file(Fa, [Src, "#annotate varp inputs \"", Line, "\"\n"]),
		  {ok, Mi} = candyspeak_varp:model(Fa, [{reach, Goal}]),
		  candyspeak_varp:prove(Mi, "--property " ++ maps:get(name, Mi) ++ "_reach",
					10, 30, Sh)
	  end,
    Ra = Ask("rising(B1) && falling(B2)"),
    Re = Inp("B1 B2 B3 : events <= 1", "rising(B1) && falling(B2)"),
    expect("inputs events <= 1: a press and a release in one cycle never; free, they are",
	   element(1, Ra) =:= found andalso element(1, Re) =:= proved, {Ra, Re}),
    Rl1 = Inp("B1 B2 B3 : low, presses <= 1", "falling(B1) && falling(B2)"),
    Rl2 = Inp("B1 B2 B3 : low, presses <= 1", "rising(B1) && rising(B2)"),
    expect("inputs low, presses <= 1: two presses (falling) never, two releases may",
	   element(1, Rl1) =:= proved andalso element(1, Rl2) =:= found, {Rl1, Rl2}),
    Rd = Inp("B1 B2 B3 : down <= 1, events <= 1", "Green'"),
    expect("inputs down <= 1: all three held never", element(1, Rd) =:= proved, Rd),
    ok = file:write_file(Fa, [Src, "#annotate varp inputs \"B1 B2 : often <= 1\"\n"]),
    Rx = candyspeak_varp:model(Fa, []),
    expect("inputs: a count it does not know is an error with its line",
	   element(1, Rx) =:= error, Rx).

%% The model view's side of candyspeak_varp: the question replaces the
%% source's reach, varp's printed trace reads back as data, and -- when varp
%% is here -- a goal on traffic.csp is reached, and not within one step.
model_check() ->
    Out = "bmc: counterexample at k=2\n"
	"  step  Green  St  u_free0_L26  input\n"
	"     0      0   0            -\n"
	"     1      0   3            1\n"
	"     2      1   3            1\n% 1\n",
    T = candyspeak_varp:trace(Out),
    expect("varp's trace reads back as rows, `-' as any value",
	   T =:= {found, 2, [[{"Green", 0}, {"St", 0}, {"u_free0_L26", '-'},
			      {"input", '-'}],
			     [{"Green", 0}, {"St", 3}, {"u_free0_L26", 1},
			      {"input", '-'}],
			     [{"Green", 1}, {"St", 3}, {"u_free0_L26", 1},
			      {"input", '-'}]]}, T),
    expect("% 0 is no trace", candyspeak_varp:trace("% 0\n") =:= {none, "% 0"},
	   candyspeak_varp:trace("% 0\n")),
    Pr = candyspeak_varp:trace("bmc: proved by 2-induction\n% TRUE\n"),
    expect("a proof reads back with its k", Pr =:= {proved, 2}, Pr),
    edge_model_check(),
    ladder_check(),
    file_check(),
    tab_check(),
    save_check(),
    lights_check(),
    direct_check(),
    click_check(),
    F = tree("examples/traffic.csp"),
    {ok, M} = candyspeak_varp:model(F, [{reach, "LongRed && Please"}]),
    Text = lists:flatten(maps:get(text, M)),
    expect("the asked reach is in the model, with what it leaves free",
	   string:find(Text, "reach     u_seen == 1 and (((u_p_LongRed) != 0) and "
			 "((Please) != 0));   // goal:") =/= nomatch andalso
	   maps:get(inputs, M) =:= ["Please"] andalso
	   lists:keyfind("red", 1, maps:get(states, M)) =:= {"red", 4},
	   {maps:get(inputs, M), maps:get(states, M)}),
    Sh = filename:join(os:getenv("HOME"), "erlang/varp/priv/varp.sh"),
    case filelib:is_regular(Sh) of
	false -> io:format("skip  varp runs (no ~s)~n", [Sh]);
	true ->
	    Ask = fun(K) ->
			  candyspeak_varp:bmc(
			    maps:get(text, M), "--timeout 30 bmc --property "
			    "traffic_reach --k-max " ++ integer_to_list(K), Sh)
		  end,
	    R10 = Ask(10),
	    expect("traffic: LongRed && Please is reached", element(1, R10) =:=
		       found, R10),
	    R1 = Ask(1),
	    expect("...but not within one step", element(1, R1) =:= none, R1),
	    prove_check(Sh),
	    varp_world_check(Sh),
	    shift_check(Sh),
	    timer_check(Sh),
	    shift_ops_check(Sh),
	    timer_varp_check(Sh),
	    fault_check(Sh),
	    float_check(Sh),
	    field_check(Sh),
	    cycle_goal_check(Sh),
	    object_check(Sh)
    end,

    %% Only the part of a guard the model cannot read is free, and one choice
    %% serves every assignment of the rule.
    ok = file:write_file("/tmp/csp_varp_abs.csp",
			 "#variable M:1 = 0\n#variable E:1 = 0\n"
			 "#variable On:1 = 0\n#timer T 100\n"
			 "E = 1, On = 0 ? M && progress(T) > 0.3\n"),
    {ok, Ma} = candyspeak_varp:model("/tmp/csp_varp_abs.csp", []),
    Ta = lists:flatten(maps:get(text, Ma)),
    expect("a guard keeps what translates; one free choice per rule",
	   maps:get(abstract, Ma) =:= [{"u_free0_L5", 5}] andalso
	   string:find(Ta, "((M) != 0) and (u_free0_L5 == 1)") =/= nomatch,
	   {maps:get(abstract, Ma), Ta}),

    %% #when is part of the guard of every rule in it, and its #end closes it
    %% and not the #in around it.
    ok = file:write_file("/tmp/csp_varp_when.csp",
			 "#variable M:1 = 0\n#variable N:4 = 0\n#states A\n"
			 "#in INIT\n  State = A\n#end\n"
			 "#in A\n#when M\n  N = 5\n#end\n  N = 1 ? N == 0\n#end\n"),
    {ok, Mw} = candyspeak_varp:model("/tmp/csp_varp_when.csp", []),
    Tw = lists:flatten(maps:get(text, Mw)),
    expect("#when gates its rules; its #end leaves the #in open",
	   string:find(Tw, "9: N = 5 ? (M) != 0") =/= nomatch andalso
	   string:find(Tw, "((St == A) and ((M) != 0))") =/= nomatch andalso
	   string:find(Tw, "((St == A) and ((N) == (0)))") =/= nomatch, Tw),

    %% The solver's lines: a kind and a condition, // a comment, blank
    %% nothing; a line not understood is said, by its number.
    Ls = csp_solve:parse("// the night\n\nassume  !(A && B)  // one at a time\n"
			 "invariant Night => !Light'\nreach Go\nreach\nfoo bar\n"),
    expect("solver: lines read, comments and blanks left out",
	   Ls =:= [{3, "assume", "!(A && B)"}, {4, "invariant", "Night => !Light'"},
		   {5, "reach", "Go"}, {6, error, "reach what?"},
		   {7, error, "not assume, invariant, reach or faults: foo"}], Ls),

    %% The query kept per file -- the lines, k and the time: the file
    %% proved last first, twenty files at most (the oldest goes), and a
    %% file whose lines are gone forgotten.
    Qs0 = [{"/f" ++ integer_to_list(I), "reach " ++ integer_to_list(I), 10, 60}
	   || I <- lists:seq(1, 20)],
    Qs1 = csp_solve:queries("/f3", {"reach X", 20, 300}, Qs0),
    Qs2 = csp_solve:queries("/new", {"reach Y", 5, 60}, Qs1),
    Qs3 = csp_solve:queries("/f1", {"  \n", 10, 60}, Qs2),
    expect("solver: a file's query goes first, twenty kept, none for empty lines",
	   hd(Qs1) =:= {"/f3", "reach X", 20, 300} andalso length(Qs1) =:= 20 andalso
	   hd(Qs2) =:= {"/new", "reach Y", 5, 60} andalso length(Qs2) =:= 20 andalso
	   lists:keyfind("/f20", 1, Qs2) =:= false andalso
	   lists:keyfind("/f1", 1, Qs3) =:= false andalso length(Qs3) =:= 19,
	   {Qs1, Qs2, Qs3}).

%% A timer is two state variables and the time before each step: declared
%% `= 1' it is started by the setup, before INIT, and a 500 ms one restarted
%% on its own timeout counts once per step, however long the step.
timer_check(Sh) ->
    F = "/tmp/csp_varp_timer.csp",
    ok = file:write_file(F, "#timer T 500 = 1\n#variable X:8 = 0\n"
			 "#variable E:1 = 0\n"
			 "X = X + 1 ? timeout(T)\nT = 1 ? timeout(T)\n"
			 "E = 1 ? elapsed(T) >= 200 && elapsed(T) < 300\n"),
    Ask = fun(Goal, K) ->
		  {ok, M} = candyspeak_varp:model(F, [{reach, Goal}]),
		  candyspeak_varp:bmc(maps:get(text, M),
				      "--timeout 30 bmc --property "
				      "csp_varp_timer_reach --k-max " ++
					  integer_to_list(K), Sh)
	  end,
    R1 = Ask("X' == 2", 1),
    R2 = Ask("X' == 2", 4),
    expect("timer: two timeouts take two steps of 500 ms or more",
	   element(1, R1) =:= none andalso element(1, R2) =:= found andalso
	   element(2, R2) =:= 2 andalso
	   [D || Row <- tl(element(3, R2)), {"u_dt", D} <- Row,
		 not (is_integer(D) andalso D >= 500)] =:= [],
	   {R1, R2}),
    %% Walking the trace: the cycle 1 -> 2 is the second timeout, read from
    %% the model's timer and the time that comes in.
    {ok, Mt} = candyspeak_varp:model(F, [{reach, "X == 2"}]),
    Vt = #{trace => {element(3, R2), Mt}, look => 1, states => []},
    Lv = csp_code:look_values(Vt),
    Lt = csp_code:look_text(Vt),
    expect("the code view walks a trace: timeout(T) holds, X changes",
	   maps:get({timeout, "T"}, Lv) =:= 1 andalso maps:get("X", Lv) =:= 1
	   andalso string:find(Lt, "step 1 -> 2:") =/= nomatch andalso
	   string:find(Lt, "X=2") =/= nomatch, {Lv, Lt}),
    #{step := Step, steps := Steps, ms := Ms, values := LVs} = csp_code:look(Vt),
    expect("the panel is told the cycle walked: step, values, the time so far",
	   {Step, Steps, maps:get("X", LVs)} =:= {2, 2, 1} andalso Ms >= 1000,
	   {Step, Steps, Ms}),
    %% An object's row is lit by the blocks it is in: drawn as a ladder with
    %% the values in (wintersbone's alarms took the panel down).
    Fo = "/tmp/csp_code_obj.csp",
    ok = file:write_file(Fo, "#module M\n  #variable N = 0\n  N = N + 1\n#end\n"
			 "#M a\n#variable X = 0\nX = a.N\n"),
    {ok, Ao} = candyspeak:parse(Fo, [sources]),
    Vo = csp_code:control(csp_code:new({?MODULE, ui}, where, {Ao, Fo}, #{}),
			  "ladder"),
    expect("an object's row drawn as a ladder, values in",
	   is_map(csp_code:refresh(csp_code:control(Vo, "obj=a"),
				   #{"X" => 1, "a.N" => 1})), nomatch),
    %% Lines added to what runs (a patch): the view laid out again with them,
    %% or it shows a program that cannot do what the node does.
    {ok, To} = file:read_file(Fo),
    Vp = csp_code:source(Vo, binary_to_list(To) ++ "#variable Y = 0\nY = X ? 1\n"),
    expect("a patch's rule is in the code view at once",
	   length(csp_code:items(Vp)) > length(csp_code:items(Vo)) andalso
	       maps:get(mode, Vp) =:= ladder,
	   {length(csp_code:items(Vo)), length(csp_code:items(Vp))}),
    expect("text that does not parse leaves the view as it was",
	   csp_code:source(Vo, "X = (\n") =:= Vo, nomatch),
    %% The solver's trace shown, then let go (the pane closed): the cycle
    %% walked in it goes with it, or the next paint looks for it there.
    {ok, At0} = candyspeak:parse(F, [sources]),
    V0 = csp_code:new({?MODULE, ui}, where, {At0, F}, #{}),
    {found, At2, Rows2} = R2,
    Vy = csp_code:trace(V0, {"reached in cycle 2: X' == 2", {At2, Rows2, Mt}}),
    expect("a trace from the solver is the code view's, said in the log",
	   element(1, maps:get(trace, Vy)) =:= Rows2 andalso
	       maps:get(look, Vy) =:= 0 andalso
	       [L || {log, "solver: reached in cycle 2" ++ _ = L}
			 <- maps:get(acts, Vy)] =/= [],
	   maps:get(acts, Vy)),
    Vn = csp_code:trace(Vy, none),
    expect("let go, no trace and no cycle to walk",
	   {maps:get(trace, Vn), maps:get(look, Vn)} =:= {none, none},
	   {maps:get(trace, Vn), maps:get(look, Vn)}),
    %% The goal is a cycle: X == 2 is what it reads, set in cycle 2 and read
    %% in cycle 3; X' == 2 what it leaves, cycle 2.
    R3 = Ask("X == 2", 4),
    expect("a goal is reached in the cycle that reads it, its inputs known",
	   element(1, R3) =:= found andalso element(2, R3) =:= 3 andalso
	       length(element(3, R3)) =:= 4 andalso
	       [D || {"u_dt", D} <- lists:last(element(3, R3))] =/= ['-'],
	   R3),
    RE = Ask("E'", 4),
    expect("timer: elapsed() is read, not guessed",
	   element(1, RE) =:= found andalso element(2, RE) =:= 1, RE).

%% A goal is a cycle: a state as it reads it, an input as it samples it, X'
%% as it leaves X, rising() between the last sample and this one. And the
%% rules' own lemmas close an induction that started in a made-up state.
cycle_goal_check(Sh) ->
    F = "/tmp/csp_varp_cycle.csp",
    ok = file:write_file(F, "#states Home Night
"
			 "#digital Win in 1
#digital Btn in 2
"
			 "#variable Heat:1 = 0
#variable Kitchen:1 = 0
"
			 "#in INIT
State = Home
#end
"
			 "#in Home Night
Heat = 1
Heat = 0 ? Win
#end
"
			 "#in Home
State = Night ? Btn
#end
"
			 "#in Night
Kitchen = 0
#end
"),
    Ask = fun(G) ->
		  {ok, M} = candyspeak_varp:model(F, [{reach, G}, {params, fixed}]),
		  candyspeak_varp:prove(M, "--property " ++ maps:get(name, M) ++
					    "_reach", 10, 30, Sh)
	  end,
    R1 = Ask("Heat && Win"),
    expect("cycle: the heat read on, the window sampled open",
	   element(1, R1) =:= found, R1),
    R2 = Ask("Heat' && Win"),
    expect("cycle: but no cycle that samples it open leaves the heat on",
	   element(1, R2) =:= proved, R2),
    R3 = Ask("State == Home && Btn && State' != Night"),
    expect("cycle: Home and the button always goes to Night",
	   element(1, R3) =:= proved, R3),
    R4 = Ask("State == Night"),
    expect("cycle: Night is read in cycle 3, the one after it is set",
	   element(1, R4) =:= found andalso element(2, R4) =:= 3, R4),
    R5 = Ask("rising(Btn) && State == Home"),
    expect("cycle: a rising edge in a goal, from the pin at rest",
	   element(1, R5) =:= found andalso element(2, R5) =:= 2, R5),
    R6 = Ask("State == Night && Kitchen"),
    expect("cycle: a light no rule turns on is proved off, by the lemma",
	   element(1, R6) =:= proved, R6),
    {ok, Mp} = candyspeak_varp:model(F, [{reach, "(Heat || Kitchen)' && Win'"},
					 {params, fixed}]),
    Tp = lists:flatten(maps:get(text, Mp)),
    %% Kitchen is written only the constant 0: the lemma may read it as 0
    expect("cycle: X' and (A || B)' are after(), what the cycle leaves",
	   lists:any(fun(K) ->
			     string:find(Tp, "reach     u_seen == 1 and ((((Heat) != 0) or "
					 "((" ++ K ++ ") != 0)) and ((Win) != 0));") =/= nomatch
		     end, ["Kitchen", "0"]), Tp),
    E = (catch candyspeak_varp:model(F, [{reach, "Win"}, {params, fixed}])),
    expect("cycle: a reach asked is fine without a prime", element(1, E) =:= ok,
	   E),
    %% The solver: lines in order, an invariant proved taken for the rest.
    Rs = csp_solve:run(F, csp_solve:parse(
			    "assume    !Btn || !Win\n"
			    "invariant Win => !Heat'\n"
			    "invariant State == Home => Heat'\n"
			    "reach     State == Night && Heat\n"
			    "reach     Heat' && Win\n"), 10),
    Got = [{I, K, C, lists:prefix(P, A), T =/= none}
	   || {{I, K, _, C, A, T}, P} <- lists:zip(Rs, ["assumed", "holds",
							   "broken in cycle",
							   "reached in cycle",
							   "never"])],
    expect("solver: assumed, proved, broken with its trace, reached, never",
	   Got =:= [{1, "assume", "", true, false}, {2, "invariant", "ok", true, false},
		    {3, "invariant", "bad", true, true}, {4, "reach", "ok", true, true},
		    {5, "reach", "bad", true, false}], Rs),
    {ok, Ma} = candyspeak_varp:model(F, [{reach, "Heat"}, {params, fixed},
					 {cycle_assumes, ["Win => !Heat'"]}]),
    expect("solver: what holds in every cycle is an assume, after the first",
	   string:find(lists:flatten(maps:get(text, Ma)),
		       "assume    u_seen == 0 or ((not ((Win) != 0)) or "
		       "(not ((Heat) != 0)));   // every cycle: Win => !Heat'")
	   =/= nomatch, maps:get(text, Ma)).

%% A shift by a constant of a value that cannot be negative is varp's own
%% shift; by a variable of few values, one such shift per value; by one that
%% can be anything, it is not translated.
shift_ops_check(Sh) ->
    F = "/tmp/csp_varp_shl.csp",
    ok = file:write_file(F, "#analog In:4 unsigned 0\n"
			 "#variable Y:8 unsigned = 0\n#variable Z:8 unsigned = 0\n"
			 "#variable B:1 unsigned = 0\n#variable N:8 unsigned = 0\n"
			 "Y = (In << 3) + 1\nZ = Y >> 2\nB = (Y >> 3) & 1\n"
			 "#variable W = 0\n#variable V = 0\n"
			 "N = Y << In\nW = W + In\nV = 1 << W\n"),
    {ok, M} = candyspeak_varp:model(F, [{reach, "Z' == 30 && B'"}]),
    T = lists:flatten(maps:get(text, M)),
    R = candyspeak_varp:bmc(maps:get(text, M), "--timeout 30 bmc --property "
			    "csp_varp_shl_reach --k-max 4", Sh),
    expect("shifts by a constant and by In:4 are modelled, by any W not",
	   string:find(T, "((In) << 3)") =/= nomatch andalso
	   string:find(T, "(In) == 15 ?") =:= nomatch andalso
	   string:find(T, "(In) == 14 ?") =/= nomatch andalso
	   maps:get(free, M) =:= ["V"] andalso
	   element(1, R) =:= found andalso element(2, R) =:= 2, {R, T}).

%% Timers in the model: a period a rule writes is a state of its own, and a
%% running timer whose period is cut below what has passed fires in the next
%% cycle, as the runtime does; progress(T) against N/2^k is D * elapsed
%% against N * period, exact in both builds; an edge on a #variable is its
%% last commit.
timer_varp_check(Sh) ->
    Ask = fun(Src, Goal, K) ->
		  F = "/tmp/csp_varp_tm.csp",
		  ok = file:write_file(F, Src),
		  {ok, M} = candyspeak_varp:model(F, [{reach, Goal}, {params, fixed}]),
		  candyspeak_varp:prove(M, "--property csp_varp_tm_reach", K, 30, Sh)
	  end,
    Cut = "#timer T 1000 = 1\n#variable Short:1 = 0\n#variable W:1 = 0\n"
	"Short = 1 ? elapsed(T) >= 300\nT.period = 100 ? Short\nW = 1 ? Short\n",
    R1 = Ask(Cut, "W && T", 12),
    R2 = Ask(Cut, "W", 12),
    expect("timer: a period cut below what has passed fires the next cycle",
	   element(1, R1) =:= proved andalso element(1, R2) =:= found, {R1, R2}),
    Prog = "#timer T 1000 = 1\n#variable H:1 = 0\nH = 1 ? progress(T) >= 0.5\n",
    R3 = Ask(Prog, "progress(T) >= 0.5 && elapsed(T) < 500", 8),
    R4 = Ask(Prog, "progress(T) >= 0.5 && elapsed(T) == 500", 8),
    expect("timer: progress(T) >= 0.5 is elapsed(T) >= 500, exactly",
	   element(1, R3) =:= proved andalso element(1, R4) =:= found, {R3, R4}),
    Edge = "#variable N:8 = 0\nN = N + 1\n#variable A:1 = 0\nA = 1 ? N == 2\n"
	"#variable Rs = 0\nRs = Rs + 1 ? rising(A)\n",
    R5 = Ask(Edge, "Rs == 1", 8),
    R6 = Ask(Edge, "Rs == 2", 8),
    expect("an edge on a #variable: one rise, in the cycle that reads it",
	   element(1, R5) =:= found andalso element(2, R5) =:= 5 andalso
	   element(1, R6) =/= found, {R5, R6}).

%% Floats are Q16.16, as the fixpoint build: a literal the runtime's own bits,
%% a store that wraps at +-32768, trunc() toward zero, round() halves away
%% from zero, min/max/abs/clip/sign as the runtime has them. The values are
%% csp's, checked by hand against `csp -c N'; a reach reads the value before
%% its cycle, so the state after step 3 is reached in cycle 4. 0.1 is
%% 6554/65536, so three of them are 0.300018310546875, not 0.3's 19661.
float_check(Sh) ->
    F = "/tmp/csp_varp_float.csp",
    ok = file:write_file(F, "#variable X float = 0.0\n#variable Y float = 0.0\n"
			 "#variable W float = 30000.0\n#variable T = 0\n#variable R = 0\n"
			 "#define STEP 0.1\nX = X + STEP\nY = X * 2.5 - 1.25\n"
			 "W = W + 1000.5\nT = trunc(Y)\nR = round(Y)\n"),
    G = "/tmp/csp_varp_float2.csp",
    ok = file:write_file(G, "#variable N:8 = 0\n#variable K = 0\n#variable Z float = 0.0\n"
			 "#variable M float = 0.0\n#variable A = 0\nN = N + 1\nK = K + 1\n"
			 "Z = clip(N * 0.25 - 0.5, 0.0, 1.0)\n"
			 "M = min(N * 1.5, 4.0) + abs(0.75 - N)\n"
			 "A = clip(K - 3, 0, 2) + sign(0.5 - N * 0.25)\n"),
    At = fun(File, Goal) ->
		 {ok, M} = candyspeak_varp:model(File, [{reach, Goal}, {params, fixed}]),
		 case candyspeak_varp:prove(M, "--property " ++ maps:get(name, M) ++
					       "_reach", 10, 30, Sh) of
		     {found, K, _} -> K;
		     R -> R
		 end
	 end,
    Got = [At(F, "W < 0.0"), At(F, "X > 0.5"), At(F, "T == -1"),
	   At(F, "R == -1 && T == 0"), At(F, "X == 0.300018310546875"),
	   At(G, "Z == 0.25"), At(G, "M == 4.25"), At(G, "A == -1")],
    expect("floats: Q16.16 wraps, rounds and clips as csp does",
	   Got =:= [4, 6, 3, 4, 4, 5, 4, 5], Got).

%% A #field over an input buffer is its bits of the bytes, as csp_bits.h has
%% them; csp read the frame 12 34 F0 2C as X 0x1234, Y 0x341, Z -16, W 3. An
%% integer that meets a float past 16 bits wraps as CVTIF does: csp gave
%% -12768.0 and -25535.75.
field_check(Sh) ->
    F = "/tmp/csp_varp_field.csp",
    ok = file:write_file(F, "#buffer F:4 in can 0x10\n#field A:16 big F[0..15]\n"
			 "#field B:12 F[4..15]\n#field S:8 integer F[16..23]\n"
			 "#field T:3 big F[27..29]\n#variable X:16 unsigned = 0\n"
			 "#variable Y:12 unsigned = 0\n#variable Z:8 integer = 0\n"
			 "#variable W:3 unsigned = 0\n"
			 "X = A ? F.rx\nY = B ? F.rx\nZ = S ? F.rx\nW = T ? F.rx\n"),
    G = "/tmp/csp_varp_cvtif.csp",
    ok = file:write_file(G, "#variable I:32 integer = 40000\n#variable Fv float = 0.0\n"
			 "#variable H float = 0.0\nFv = I * 0.5\nH = I + 0.25\n"),
    Ask = fun(File, Goal) ->
		  {ok, M} = candyspeak_varp:model(File, [{reach, Goal}]),
		  case candyspeak_varp:prove(M, "--property " ++ maps:get(name, M) ++
						 "_reach", 4, 30, Sh) of
		      {found, K, _} -> {found, K};
		      R -> R
		  end
	  end,
    Frame = "State == NORMAL && F.rx && F[0] == 0x12 && F[1] == 0x34 && "
	"F[2] == 0xF0 && F[3] == 0x2C",
    Got = [Ask(F, Frame ++ " && X' == 0x1234 && Y' == 0x341 && Z' == -16 && W' == 3"),
	   Ask(F, Frame ++ " && (X' != 0x1234 || Y' != 0x341 || Z' != -16 || W' != 3)"),
	   Ask(G, "I == 40000 && Fv' == -12768.0 && H' == -25535.75"),
	   Ask(G, "I == 40000 && (Fv' != -12768.0 || H' != -25535.75)")],
    expect("fields read the bits csp reads; a wide integer wraps into Q16.16",
	   Got =:= [{found, 2}, {proved, 0}, {found, 1}, {proved, 0}], Got).

%% Fault modes: X.true is the world, X what the program reads; a fault is
%% allowed for the run and active from some step on; `faults max=K' bounds
%% the allowed ones, and the solver's `faults K' line asks with another K.
fault_check(Sh) ->
    F = "/tmp/csp_varp_fault.csp",
    ok = file:write_file(F, "#digital Enable in 2\n#analog Temp:12 in 3\n"
			 "#digital Out out 9\nOut = Enable\n"
			 "#annotate varp Enable stuck0=true delay=3 invert=true\n"
			 "#annotate varp Temp stuck=4095 offset=-40 min=0 max=4000\n"
			 "#annotate varp faults max=1\n"),
    Ask = fun(File, Goal, Max) ->
		  {ok, M} = candyspeak_varp:model(File, [{reach, Goal}, {params, fixed},
							 {fault_max, Max}]),
		  R = candyspeak_varp:prove(M, "--property " ++ maps:get(name, M) ++
						"_reach", 8, 30, Sh),
		  case R of
		      {found, _, Rows} ->
			  {found, [N || {N, 1} <- lists:last(Rows),
					lists:suffix(".allowed", N)]};
		      _ -> element(1, R)
		  end
	  end,
    One = "Enable.true && !Enable",
    Two = "Enable.true && !Enable && Temp == 4095 && Temp.true < 100",
    R1 = [Ask(F, One, 0), Ask(F, Two, 1), Ask(F, Two, 2)],
    %% either fault of Enable makes it read 0 while the world says 1: which
    %% one the trace has is varp's choice
    expect("faults: none breaks nothing, one fault one thing, two need two",
	   case R1 of
	       [proved, proved, {found, [E, "Temp.stuck.allowed"]}] ->
		   lists:member(E, ["Enable.stuck0.allowed", "Enable.delay.allowed"]);
	       _ -> false
	   end, R1),
    R2 = Ask(F, "Temp > 4000", 1),
    expect("faults: a stuck sensor reads outside the world's range",
	   R2 =:= {found, ["Temp.stuck.allowed"]}, R2),
    D = "/tmp/csp_varp_delay.csp",
    ok = file:write_file(D, "#digital B in 2\n#digital Out out 9\nOut = B\n"
			 "#annotate varp B delay=2\n"
			 "#annotate varp inputs \"B: events <= 0\"\n"),
    R3 = [Ask(D, "B != B.true", 1), Ask(D, "rising(B)", 1)],
    expect("faults: a delay of a world that does not move shows nothing",
	   R3 =:= [proved, proved], R3),
    Rs = csp_solve:run(F, csp_solve:parse("faults 0\nreach " ++ One ++ "\n"
					   "faults 1\nreach " ++ One ++ "\n"), 8),
    Got = [{K, C} || {_, K, _, C, _, _} <- Rs],
    H = "/tmp/csp_varp_hidden.csp",
    ok = file:write_file(H, "#digital B in 2\n#digital C in 3\n#digital Out out 9\n"
			 "Out = B && C\n#annotate varp B hidden\n#annotate varp C stuck1\n"),
    {ok, Mh} = candyspeak_varp:model(H, [{reach, "Out && !C.true"}]),
    Rh = candyspeak_varp:prove(Mh, "--property csp_varp_hidden_reach", 6, 30, Sh),
    expect("varp: a hidden name is left out of the trace; a bare key is a mode",
	   element(1, Rh) =:= found andalso
	   not lists:keymember("B", 1, lists:last(element(3, Rh))) andalso
	   lists:keymember("C.true", 1, lists:last(element(3, Rh))), Rh),
    expect("solver: `faults K' asks the lines after it with K faults",
	   Got =:= [{"faults", ""}, {"reach", "bad"}, {"faults", ""}, {"reach", "ok"}],
	   Rs).

%% Objects are flattened: every member once per instance as `a.N', its own
%% State, a static binding written in the instance's INIT, a timer's period
%% from its line. Two counters on one module are two counters.
object_check(Sh) ->
    F = "/tmp/csp_varp_obj.csp",
    ok = file:write_file(F, "#module Cnt\n  #states Up\n"
			 "  #variable N:4 unsigned = 0\n  #variable Go:1 in = 0\n"
			 "  #timer T 100 = 1\n"
			 "  #in INIT\n    State = Up\n  #end\n"
			 "  #in Up\n    N = N + 1, T = 1 ? Go && timeout(T)\n  #end\n"
			 "#end\n"
			 "#digital In:1 in\n"
			 "#Cnt a Go = 1\n#Cnt b T.period = 300\n"
			 "b.Go = In\n"),
    {ok, M} = candyspeak_varp:model(F, [{reach, "a.N == 2 && b.N == 1"}]),
    T = lists:flatten(maps:get(text, M)),
    expect("objects: a member per instance, a State each, names kept",
	   string:find(T, "state a_State:") =/= nomatch andalso
	   string:find(T, "next(a_Go) == 1") =/= nomatch andalso
	   string:find(T, "u_el_b_T + u_dt >= 300") =/= nomatch andalso
	   maps:get("a_N", maps:get(names, M)) =:= "a.N", T),
    Ask = fun(K) ->
		  candyspeak_varp:bmc(maps:get(text, M),
				      "--timeout 30 bmc --property "
				      "csp_varp_obj_reach --k-max " ++
					  integer_to_list(K), Sh)
	  end,
    R2 = Ask(2),
    R6 = Ask(6),
    expect("objects: a and b count apart",
	   element(1, R2) =:= none andalso element(1, R6) =:= found, {R2, R6}),
    D = "demo/dl1200_deb_lib.csp",
    {ok, Md} = candyspeak_varp:model(D, [{reach, "EnDb.Out'"}, {params, fixed}]),
    AskD = fun(K) ->
		   candyspeak_varp:bmc(maps:get(text, Md),
				       "--timeout 30 bmc --property "
				       "dl1200_deb_lib_reach --k-max " ++
					   integer_to_list(K), Sh)
	   end,
    R7 = AskD(7),
    R8 = AskD(8),
    expect("dl1200_deb_lib: lib/debounce settles in five ticks",
	   element(1, R7) =:= none andalso element(1, R8) =:= found andalso
	   element(2, R8) =:= 8, {R7, element(1, R8)}).

%% dl1200_shift.csp: five equal samples, two bits each, before Enable is
%% believed -- so EnDeb cannot be on within five steps, and is at six.
shift_check(Sh) ->
    F = "demo/dl1200_shift.csp",
    case filelib:is_regular(F) of
	false -> io:format("skip  dl1200_shift (no ~s)~n", [F]);
	true ->
	    {ok, M} = candyspeak_varp:model(F, [{reach, "EnDeb'"},
						 {params, fixed}]),
	    Ask = fun(K) ->
			  candyspeak_varp:bmc(
			    maps:get(text, M), "--timeout 30 bmc --property "
			    "dl1200_shift_reach --k-max " ++ integer_to_list(K),
			    Sh)
		  end,
	    expect("dl1200: the replay sends CanFrame on 0x30 (CANID)",
		   maps:get(frames, M) =:= [{"CanFrame", 48, 8}],
		   maps:get(frames, M)),
	    expect("dl1200: no rule sees a frame in INIT",
		   string:find(lists:flatten(maps:get(text, M)),
			       "(St == INIT ? 0 : CanFrame_rx)") =/= nomatch,
		   nomatch),
	    R5 = Ask(5),
	    R10 = Ask(10),
	    expect("shift register: EnDeb needs five samples",
		   element(1, R5) =:= none andalso
		   element(1, R10) =:= found andalso element(2, R10) =:= 6,
		   {R5, element(2, R10)})
    end.

last_fired(Acc) ->
    receive
	{csp_fired, _, Rs} -> last_fired(Rs);
	{csp_state, _, _}  -> last_fired(Acc)
    after 0 -> Acc
    end.

varp_gen_check() ->
    F = "demo/home.csp",
    case filelib:is_regular(F) of
	false -> io:format("skip  varp generator (no home.csp)~n");
	true ->
	    {ok, Io} = candyspeak_varp:translate(F),
	    Text = lists:flatten(Io),
	    expect("varp model names its states",
		   string:find(Text, "define Home 3;") =/= nomatch andalso
		   string:find(Text, "St == Home or St == Night") =/= nomatch,
		   nomatch),
	    %% a state whose name a signal already has keeps the number
	    Clash = "#digital Led out 8\n#variable Home = 0\n"
		    "#states Home Away\n#in INIT\n    State = Home\n#end\n",
	    Tmp = "/tmp/csp_varp_clash.csp",
	    ok = file:write_file(Tmp, Clash),
	    {ok, Io2} = candyspeak_varp:translate(Tmp),
	    T2 = lists:flatten(Io2),
	    expect("a state whose name is taken keeps its number",
		   string:find(T2, "define Home") =:= nomatch andalso
		   string:find(T2, "define Away 4;") =/= nomatch,
		   nomatch),

	    %% The runtime SKIPS a reserved name in #states -- FAILSAFE resolves
	    %% to the built-in 2 and takes no slot, so A is 3 (measured). Getting
	    %% this wrong shifted every state by one and defined FAILSAFE twice:
	    %% a model of a different program, with nothing to show it.
	    Res = "#states FAILSAFE A B\n#digital L out 8\n",
	    Tmp2 = "/tmp/csp_varp_reserved.csp",
	    ok = file:write_file(Tmp2, Res),
	    {ok, Io3} = candyspeak_varp:translate(Tmp2),
	    T3 = lists:flatten(Io3),
	    expect("a reserved name in #states takes no slot",
		   string:find(T3, "define A 3;") =/= nomatch andalso
		   string:find(T3, "define B 4;") =/= nomatch andalso
		   string:find(T3, "define FAILSAFE 3;") =:= nomatch,
		   nomatch),

	    %% #import: a program split in two is the SAME program. home.csp cut
	    %% at its first #states or #in -- declarations before, logic after
	    %% -- and the logic half importing the rest must translate to exactly
	    %% the text the whole file does. Same basename in both directories,
	    %% since the header names the file.
	    {ok, HomeBin} = file:read_file(F),
	    HomeLines = string:split(binary_to_list(HomeBin), "\n", all),
	    {Decls, Logic} =
		lists:splitwith(fun(L) -> not (lists:prefix("#states", L) orelse
					       lists:prefix("#in", L)) end,
				HomeLines),
	    Join = fun(Ls) -> lists:flatten(lists:join("\n", Ls)) end,
	    ok = filelib:ensure_dir("/tmp/csp_varp_split/x"),
	    ok = filelib:ensure_dir("/tmp/csp_varp_whole/x"),
	    ok = file:write_file("/tmp/csp_varp_split/decls.csp", Join(Decls)),
	    ok = file:write_file("/tmp/csp_varp_split/home.csp",
				 Join(["#import \"decls.csp\"" | Logic])),
	    ok = file:write_file("/tmp/csp_varp_whole/home.csp", HomeBin),
	    {ok, IoS} = candyspeak_varp:translate("/tmp/csp_varp_split/home.csp"),
	    {ok, IoW} = candyspeak_varp:translate("/tmp/csp_varp_whole/home.csp"),
	    %% The rules are all in the logic half, so their line numbers move
	    %% by the declarations cut out -- that and nothing else.
	    NoLines = fun(Io) ->
			      NL1 = re:replace(lists:flatten(Io), "_L[0-9]+", "_L",
					       [global, {return, list}]),
			      NL2 = re:replace(NL1, "//   [0-9]+:", "//   N:",
					       [global, {return, list}]),
			      %% an annotation in the imported half says its file
			      NL3 = re:replace(NL2, "// line [A-Za-z0-9_.]+\\.csp:", "// line ",
					       [global, {return, list}]),
			      NL4 = re:replace(NL3, "// line [0-9]+", "// line N",
					       [global, {return, list}]),
			      re:replace(NL4, "//   line [0-9]+", "//   line N",
					 [global, {return, list}])
		      end,
	    expect("an #import-split program translates to the same model",
		   Decls =/= [] andalso Logic =/= [] andalso
		   NoLines(IoS) =:= NoLines(IoW),
		   {length(Decls), length(Logic)}),

	    %% A rule that lives in an IMPORTED file is shown as file:line, and
	    %% its free input says the file too: "28" alone would point at a
	    %% line of the file being translated.
	    ok = file:write_file("/tmp/csp_varp_split/rules.csp",
				 "#digital A in 2\n#digital B out 8\n"
				 "B = 1 ? A == 1 && progress(T) > 0.3\n"),
	    ok = file:write_file("/tmp/csp_varp_split/top.csp",
				 "#timer T 100\n#import \"rules.csp\"\n"),
	    {ok, IoR} = candyspeak_varp:translate("/tmp/csp_varp_split/top.csp"),
	    TR = lists:flatten(IoR),
	    expect("a rule from an imported file is located as file:line",
		   string:find(TR, "rules.csp:3: B = 1") =/= nomatch andalso
		   string:find(TR, "u_free0_rules_L3") =/= nomatch,
		   TR),

	    %% ...and a missing import is an error, not a smaller model
	    ok = file:write_file("/tmp/csp_varp_split/broken.csp",
				 "#import \"nowhere.csp\"\n#digital L out 8\n"),
	    expect("an #import that finds nothing fails the translation",
		   element(1, candyspeak_varp:translate(
				"/tmp/csp_varp_split/broken.csp")) =:= error,
		   nomatch),

	    %% ...and a duplicate keeps the first, as the runtime does
	    Dup = "#states a b c d\n#states d e\n#digital L out 8\n",
	    Tmp3 = "/tmp/csp_varp_dup.csp",
	    ok = file:write_file(Tmp3, Dup),
	    {ok, Io4} = candyspeak_varp:translate(Tmp3),
	    T4 = lists:flatten(Io4),
	    expect("a duplicate state keeps the first number",
		   string:find(T4, "define d 6;") =/= nomatch andalso
		   string:find(T4, "define e 7;") =/= nomatch, nomatch)
    end.

home_checks() ->
    F = "demo/home.csp",
    case filelib:is_regular(F) of
	false -> io:format("skip  home (not found)~n");
	true ->
	    %% cold, window shut: the heater runs
	    A = settle(F, [{"IndoorTemp", 150}]),
	    expect("home: heater runs when cold",
		   maps:get("Heater", A, 0) =:= 1, A),
	    %% cold, window open: it must not
	    B = settle(F, [{"IndoorTemp", 150}, {"LivingWindow", 1}]),
	    expect("home: no heating into an open window",
		   maps:get("Heater", B, 1) =:= 0, B),
	    %% a door, alarm disarmed: silence
	    C = settle(F, [{"FrontDoor", 1}]),
	    expect("home: siren silent while disarmed",
		   maps:get("Siren", C, 1) =:= 0, C),
	    %% ArmButton is a SWITCH, so it is held on -- `!ArmButton && Armed'
	    %% disarms on release, which is what a switch should do. Pressing and
	    %% releasing it (as this test first did) disarms before the door is
	    %% ever opened.
	    %%
	    %% And a switch rather than a push button for a practical reason:
	    %% holding a mouse button down means not clicking anything else, so
	    %% an armed house could not be poked at.
	    D = settle(F, [{"ArmButton", 1}], [{"FrontDoor", 1}]),
	    expect("home: siren sounds when armed and the door opens",
		   maps:get("Siren", D, 0) =:= 1, D),

	    %% ...and turning the switch off disarms, siren included
	    E = settle(F, [{"ArmButton", 1}, {"FrontDoor", 1}],
		       [{"ArmButton", 0}]),
	    expect("home: the switch off disarms and silences",
		   maps:get("Armed", E, 1) =:= 0 andalso
		   maps:get("Siren", E, 1) =:= 0, E),

	    %% The net must not fire in normal use, and must fire when prevention
	    %% is missing. Compared by STATE NUMBER against each other rather
	    %% than against a literal: the numbering is not the declaration
	    %% order (Home came out 3 and FAILSAFE 2), so a magic number here
	    %% would be a guess that happens to pass.
	    net_check(maps:get("State", B, -1))
    end.

%% Same file with the window guard deleted: the violation now persists, and the
%% net has to catch it and land softly.
net_check(NormalState) ->
    {ok, Src} = file:read_file("demo/home.csp"),
    Lines = string:split(binary_to_list(Src), "\n", all),
    Broken = [L || L <- Lines,
		   string:find(L, "Heater = 0 ? LivingWindow") =:= nomatch],
    Tmp = "/tmp/home_no_guard.csp",
    ok = file:write_file(Tmp, string:join(Broken, "\n")),
    V = settle(Tmp, [{"IndoorTemp", 150}], [{"LivingWindow", 1}]),
    Failsafe = maps:get("State", V, -1),
    expect("home: the net does not fire when prevention works",
	   NormalState =/= -1, NormalState),
    expect("home: the net catches a real violation",
	   Failsafe =/= NormalState, {normal, NormalState, broken, Failsafe}),
    %% and the landing is what makes FAILSAFE safe rather than merely stopped
    expect("home: FAILSAFE lands softly (lights on, heat off)",
	   maps:get("HallLight", V, 0) =:= 1 andalso
	   maps:get("OutdoorLamp", V, 0) =:= 1 andalso
	   maps:get("Heater", V, 1) =:= 0, V).

settle(F, Sets) -> settle(F, Sets, []).

%% Drive csp to a settled state with the given inputs, in two rounds so a
%% button can be pressed and released.
settle(F, Sets1, Sets2) ->
    %% Dumps from the PREVIOUS test's csp may still be in the mailbox, and they
    %% would be merged in as though they came from this program. That is not
    %% hypothetical: it made the first run of this check read cpx_rotate's
    %% pixels and report that home.csp had no heater.
    flush(),
    {ok, L} = csp_link:open(csp_exe(), [F]), track(L),
    Last = steps(L, 3, #{}),                       % reach Home first
    Last1 = apply_sets(L, Sets1, Last),
    Last2 = apply_sets(L, Sets2, Last1),
    csp_link:close(L),
    timer:sleep(250),
    Last2.

apply_sets(_L, [], Acc) -> Acc;
apply_sets(L, Sets, Acc) ->
    [csp_link:set(L, N, V) || {N, V} <- Sets],
    steps(L, 4, Acc).

steps(_L, 0, Acc) -> Acc;
steps(L, N, Acc) ->
    csp_link:tick(L),
    timer:sleep(60),
    Acc1 = receive {csp_state, _, V} -> maps:merge(Acc, maps:from_list(V))
	   after 0 -> Acc
	   end,
    steps(L, N - 1, Acc1).

array_check() ->
    F = tree("examples/cpx_rotate.csp"),
    case filelib:is_regular(F) of
	false -> io:format("skip  array (no cpx_rotate.csp)~n");
	true ->
	    {ok, A} = candyspeak:parse(F),
	    Ws = candid:widgets(A),
	    Px = [N || {pixel, N, _} <- Ws],
	    expect("an analog array becomes one widget per element",
		   Px =:= ["P[" ++ integer_to_list(I) ++ "]"
			   || I <- lists:seq(0, 9)], Px),
	    %% and the values reach those names
	    flush(),
	    {ok, L} = csp_link:open(csp_exe(), [F]), track(L),
	    {Vals, Lit} = lit_px(L, Px, 25, #{}, []),
	    csp_link:close(L),
	    timer:sleep(300),
	    expect("array elements get values from the dump",
		   length([1 || N <- Px, maps:is_key(N, Vals)]) =:= 10,
		   maps:keys(Vals)),
	    %% One pixel is lit at a time and it travels. The dump is a --delta,
	    %% so an element that changes alone has to say which one it is: when
	    %% it came out unnamed the lit pixel stayed put and others stuck on.
	    expect("one pixel lit at a time",
		   lists:all(fun(Ns) -> length(Ns) =< 1 end, Lit), Lit),
	    expect("the lit pixel travels",
		   length(lists:usort(lists:append(Lit))) >= 5, Lit)
    end.

%% After each tick: the merged values, and which pixels are non-zero.
lit_px(_L, _Px, 0, Acc, Lit) -> {Acc, lists:reverse(Lit)};
lit_px(L, Px, N, Acc, Lit) ->
    csp_link:tick(L),
    timer:sleep(60),
    Acc1 = merge_all(Acc),
    On = [P || P <- Px, maps:get(P, Acc1, 0) =/= 0],
    lit_px(L, Px, N - 1, Acc1, [On | Lit]).

%% Every dump that has arrived, in order: a tick can run more than one cycle.
merge_all(Acc) ->
    receive {csp_state, _, V} -> merge_all(maps:merge(Acc, maps:from_list(V)))
    after 0 -> Acc
    end.

flush() ->
    receive
	{csp_state, _, _} -> flush();
	{csp_fired, _, _} -> flush();
	{csp_exit, _}     -> flush()
    after 0 -> ok
    end.

%% A node's console on tcp: a csp behind a relay stands in for one. The link
%% reads its program with /dump rom (nothing stored, so no patch) and its
%% values with /dump state, named as the panel names them.
node_checks() ->
    expect("the target field reads",
	   [element(1, T) || S <- ["", "can0", "/dev/ttyACM0@9600 rom",
				   "h:2323 image=A", "local image=A", "h:x"],
			     T <- [csp_cmd:target(S)]] =:=
	       [ok, ok, ok, ok, error, error], nomatch),
    {ok, LS} = gen_tcp:listen(0, [list, {packet, line}, {active, false},
				  {reuseaddr, true}]),
    {ok, Port} = inet:port(LS),
    spawn(fun() -> relay(LS) end),
    flush(),
    {ok, T} = csp_cmd:target("localhost:" ++ integer_to_list(Port)),
    {ok, L} = csp_link:open(T, csp_exe(), []), track(L),
    Said = link_said(""),
    expect("a node's program is read from its dumps",
	   string:find(Said, "declarations") =/= nomatch, Said),
    {Listed, NodeDs} = receive {csp_program, Text, Ds0} -> {Text, Ds0}
		       after 3000 -> {"", []}
		       end,
    Info = proplists:get_value(info, NodeDs, none),
    expect("the node says what it is first: its format, room and slots",
	   is_map(Info) andalso maps:get(rom, Info) =:= 23 andalso
	   maps:get(float, Info) =:= fixpoint andalso
	   maps:get(total, maps:get(ram, Info)) > 0 andalso
	   string:find(Said, "Q16.16 little-endian") =/= nomatch, {Info, Said}),
    %% said after the declarations
    Null = receive {csp_link, N} -> lists:flatten(N) after 2000 -> "" end,
    expect("a transport the node lacks is said: its buffer, the null device",
	   string:find(Null, "i2c 1 0x68 0x3b (Imu) is the null device")
	   =/= nomatch, Null),
    expect("and comes back as source, listed off its image",
	   string:find(Listed, "#Cnt a") =/= nomatch andalso
	   string:find(Listed, "K=K+1 ? timeout(T)") =/= nomatch, Listed),
    csp_link:tick(L),
    V1 = node_state(),
    expect("a node's state reads by name, objects and signs right",
	   maps:get("a.N", V1, x) =/= x andalso maps:get("b.N", V1, x) =/= x
	   andalso maps:get("Neg", V1) =:= -5
	   andalso maps:get("Big", V1) =:= 16#FFFFFFF0, V1),
    csp_link:pause(L),
    csp_link:tick(L),
    {C1, P1} = node_cycle(),
    csp_link:step(L, 3),
    {C2, P2} = node_cycle(),
    expect("stepping a node runs that many cycles and reads them",
	   C2 =:= C1 + 3 andalso
	   maps:get("b.N", P2) =:= (maps:get("b.N", P1) + 6) band 255,
	   {C1, C2, P1, P2}),
    %% What fired on a node is worked out: one step from P2, by the program
    %% listed off it, gives P3 where it can be known -- K too, the dump says
    %% whether T fired, and the objects' a.N and b.N.
    csp_link:step(L, 1),
    {C3, P3} = node_cycle(),
    {ok, La} = candyspeak:parse_text(Listed, "/tmp/candid_node_listing.csp", [sources]),
    Pg = candyspeak_eval:prog(La, "/tmp/candid_node_listing.csp"),
    #{values := Vs, fired := Fd} =
	candyspeak_eval:cycle(Pg, P2, candyspeak_eval:sampled(Pg, P3)),
    Same = ["Neg", "Big", "K", "Arr[1]", "Arr[2]", "a.N", "b.N"],
    Lines = lists:zip(lists:seq(1, length(string:split(Listed, "\n", all))),
		      string:split(Listed, "\n", all)),
    [Nr] = [I || {I, Ln} <- Lines, string:find(Ln, "Step") =/= nomatch,
		 string:find(Ln, "N=N") =/= nomatch],
    expect("node: a step is worked out from the dump before it",
	   C3 =:= C2 + 1 andalso
	   lists:member({"b", "/tmp/candid_node_listing.csp", Nr}, Fd) andalso
	   [maps:get(N, Vs) || N <- Same] =:= [maps:get(N, P3) || N <- Same],
	   {C3, Fd, Vs, P3}),
    %% and the timer's rules with it: stepped until T has fired, K's rule and
    %% the restart are among those worked out -- T restarted in the cycle it
    %% fired still dumps as fired.
    {P4, P5} = until_fired(L, P3, 40),
    #{fired := Fd5, values := V5} =
	candyspeak_eval:cycle(Pg, P4, candyspeak_eval:sampled(Pg, P5)),
    Tr = [{"", "/tmp/candid_node_listing.csp", I}
	  || {I, Ln} <- lists:zip(lists:seq(1, length(string:split(Listed, "\n", all))),
				  string:split(Listed, "\n", all)),
	     string:find(Ln, "timeout(T)") =/= nomatch],
    expect("node: a step where the timer fired lights its rules",
	   maps:get("T.fired", P5, 0) =:= 1 andalso length(Tr) =:= 2 andalso
	   Tr -- Fd5 =:= [] andalso
	   maps:get("K", V5) =:= maps:get("K", P5), {Fd5, Tr, P4, P5}),
    csp_link:close(L),
    %% A line of the image torn on the way is asked for again, and the
    %% program still comes.
    spawn(fun() -> relay_torn(LS, true) end),
    {ok, Lt} = csp_link:open(T, csp_exe(), []), track(Lt),
    Again = receive {csp_program, Tx, _} -> Tx after 5000 -> "" end,
    csp_link:close(Lt),
    drain_link(),
    expect("node: a torn line of the image is read again",
	   Again =:= Listed, Again),
    %% From an empty tab -- nothing runs, so nothing to retarget -- a node
    %% typed in the target field is connected to and gets its tab.
    spawn(fun() -> relay(LS) end),
    C0 = calls(),
    Pn = track_panel(spawn(fun() -> candid:run(fake_ws, "panel") end)),
    timer:sleep(?SETTLE),
    Bar = hd(tl([list_to_integer(string:trim(string:prefix(X, "event ")))
		 || X <- lists:dropwhile(fun(X) -> X =/= "createElement select"
					 end, lists:nthtail(length(C0), calls())),
		    lists:prefix("event ", X)])),
    C1n = calls(),
    Where = "localhost:" ++ integer_to_list(Port),
    Pn ! {notify, Bar, local, "target=" ++ Where},
    timer:sleep(3000),
    %% the page gets UTF-8 (candid_wse:u), and the stub logs it as it came
    Label = "createTextNode " ++
	binary_to_list(unicode:characters_to_binary("\x{25CF} " ++ Where)),
    Tab = [X || X <- lists:nthtail(length(C1n), calls()), X =:= Label],
    Pn ! stop,
    timer:sleep(300),
    expect("node: typed in from an empty tab, it is connected to and gets "
	   "its tab", Tab =/= [], Tab).

%% The chat's own parts, without a model: its tools are well formed, the
%% manual answers, `check' says what csp says, and the panel's half keeps a
%% node out of the chat's hands unless candid.config lets it in.
chat_checks() ->
    Tools = csp_chat:tools(),
    expect("chat: every tool has a name, a description and an object schema",
	   lists:all(fun(#{name := N, description := D,
			   schema := #{type := <<"object">>}}) ->
			     is_binary(N) andalso is_binary(D);
			(_) -> false
		     end, Tools), length(Tools)),
    Man = lists:flatten(io_lib:format("~ts", [csp_chat:manual(tree(""), <<"timer period">>)])),
    expect("chat: the manual answers a query", string:find(Man, "#timer") =/= nomatch,
	   string:slice(Man, 0, 80)),
    Info = #{exe => csp_exe()},
    Good = csp_chat:check(Info, <<"#digital Led out 0:13\nLed = 1\n">>),
    {error, Bad} = csp_chat:check(Info, <<"#variable X = 0\nX = X +\nY = 1\n">>),
    BadS = lists:flatten(io_lib:format("~ts", [Bad])),
    expect("chat: check says ok, or the line csp complains about",
	   Good =:= ok andalso string:find(BadS, "program:2") =/= nomatch, BadS),
    Node = #{last => #{"X" => 1}, clock => {7, 0}, mode => run, local => false,
	     link => none},
    expect("chat: a node is not driven unless candid.config says so",
	   element(1, csp_chat:panel_tool(<<"set">>, #{<<"name">> => <<"X">>,
						       <<"value">> => 2}, Node))
	   =:= error, nomatch),
    {ok, St} = csp_chat:panel_tool(<<"state">>, #{}, Node),
    expect("chat: the state reads with its cycle",
	   string:find(lists:flatten(io_lib:format("~s", [St])), "cycle 7") =/= nomatch,
	   St),
    Ctx = #{chat => self(), panel => self(), made => [],
	    info => #{file => "demo/gate.csp", root => tree(""),
		      exe => csp_exe(), demo_dir => "demo"}},
    Turn = csp_chat:converse([#{role => user, content => <<"hej">>}], Ctx,
			     #{backend => fake_llm}),
    Last = case Turn of
	       {ok, All} -> maps:get(content, lists:last(All));
	       Other -> Other
	   end,
    expect("chat: a turn runs the tools and comes back with the answer",
	   Last =:= <<"check said: ok">>, Last),
    expect("chat: stepping a running program asks to pause first",
	   element(1, csp_chat:panel_tool(<<"step">>, #{},
					  Node#{local := true})) =:= error,
	   nomatch),
    %% The rules by csp's numbers, which are not line numbers: a #timer whose
    %% period is a #param sets it in a rule (csp lists it in an #in INIT
    %% block), rule 1, so the program's first rule of its own is 2.
    Tmp = filename:join(os:getenv("TMPDIR", "/tmp"), "candid_rules.csp"),
    ok = file:write_file(Tmp, "#param Per = 50\n#timer T Per = 1\n"
			 "#analog P[4]:16 out 9:0..3\n#variable I = 0\n"
			 "P[I % 4] = 0 ? timeout(T)\n"
			 "P[(I + 1) % 4] = 7 ? timeout(T)\n"
			 "T = 1, I = I + 1 ? timeout(T)\n"),
    Rl = lists:flatten(io_lib:format("~ts", [csp_chat:rule_list(Tmp)])),
    expect("chat: the program's rules come with the numbers #disable takes",
	   string:find(Rl, "rule 2  line 5  P[I % 4] = 0 ? timeout(T)") =/= nomatch
	   andalso string:find(Rl, "rule 4  line 7") =/= nomatch, Rl),
    Prog = "#digital B in 2\n#digital Led out 13\nLed = 1 ? B\nLed = 0 ? !B\n",
    F = candid_file:from_node("node", Prog, []),
    Here = Node#{local := true, file => F},
    Sw = csp_chat:panel_tool(<<"disable">>, #{<<"rules">> => [2]}, Here),
    expect("chat: disable sends #disable as typed and marks the rule off",
	   case Sw of
	       {switch, F1, "#disable 2", {ok, _}} ->
		   candid_file:rules(F1) =:= {ok, [{1, 3, "Led = 1 ? B", false},
						   {2, 4, "Led = 0 ? !B", true}]};
	       _ -> false
	   end, Sw),
    %% Lines added to what runs: checked with the program, sent as typed.
    Ex = Here#{exe => csp_exe()},
    Add = csp_chat:panel_tool(<<"add">>, #{<<"lines">> => <<"Led = 1 ? B && B\n">>}, Ex),
    expect("chat: add checks the program with the lines and sends them",
	   case Add of
	       {append, Fa, ["Led = 1 ? B && B"], {ok, _}} ->
		   lists:last(string:split(string:trim(
					     element(2, candid_file:text(Fa))), "\n",
					   all)) =:= "Led = 1 ? B && B";
	       _ -> false
	   end, Add),
    expect("chat: lines that do not compile are not sent",
	   element(1, csp_chat:panel_tool(<<"add">>,
					  #{<<"lines">> => <<"Led = ? B\n">>},
					  Ex)) =:= error, nomatch),
    %% One dialog per panel: switching files puts one away and brings the
    %% other back, said again.
    application:set_env(candid, chat, []),        % on, for this one
    Chat = csp_chat:start({?MODULE, self()}, #{root => tree(""), exe => csp_exe(),
					       demo_dir => "demo"}),
    application:set_env(candid, chat, off),
    csp_chat:attach(Chat, #{file => "a.csp"}),
    Chat ! {stub_send, "//hej"},
    csp_chat:attach(Chat, #{file => "b.csp"}),
    csp_chat:attach(Chat, #{file => "a.csp"}),
    timer:sleep(200),
    unlink(Chat), exit(Chat, kill),
    Seen = stub_seen([]),
    expect("chat: a dialog per panel, back again when its panel is",
	   Seen =:= [{user, "//hej"}, cleared, {note, "the chat about b.csp"},
		     cleared, {user, "//hej"}], Seen),
    expect("chat: a rule that is not there is not sent",
	   element(1, csp_chat:panel_tool(<<"enable">>, #{<<"rules">> => [1, 9]},
					  Here)) =:= error, nomatch).

%% The chat's pane, as the test sees it: what is said, and when it is cleared.
pane(Pid, _Title) -> Pid.
show(_Pid, _P, _On) -> ok.
say(Pid, _P, Who, Text) ->
    Pid ! {stub, {Who, lists:flatten(io_lib:format("~ts", [Text]))}}, ok.
clear(Pid, _P) -> Pid ! {stub, cleared}, ok.
busy(_Pid, _P, _On) -> ok.
event(_P, {stub_send, T}) -> {send, T};
event(_P, _Msg) -> none.

stub_seen(Acc) ->
    receive
	{stub, X} -> stub_seen([X | Acc]);
	{chat_direct, _, _} -> stub_seen(Acc)
    after 0 -> lists:reverse(Acc)
    end.

relay(LS) -> relay_torn(LS, false).

%% Torn: the first line at offset 32 the node sends goes out with a byte
%% changed, as a noisy line would.
relay_torn(LS, Torn) ->
    put(torn, Torn),
    {ok, S} = gen_tcp:accept(LS),
    inet:setopts(S, [{active, true}]),
    P = open_port({spawn_executable, csp_exe()},
		  [{args, ["-i", "--no-eeprom", "--exit-on-eof", "-e", "/tmp/candid_none.db",
			   tree("tests/dump/node.csp")]},
		   use_stdio, stderr_to_stdout, {line, 4096}, exit_status]),
    relay(S, P).

relay(S, P) ->
    receive
	{tcp, S, Line} -> port_command(P, Line), relay(S, P);
	{P, {data, {_, Line}}} ->
	    L = case {get(torn), Line} of
		    {true, "32 " ++ [C | Rest]} ->
			put(torn, false),
			"32 " ++ [case C of $0 -> $1; _ -> $0 end | Rest];
		    _ -> Line
		end,
	    gen_tcp:send(S, [L, "\n"]), relay(S, P);
	{tcp_closed, S} -> port_command(P, "/quit\n");
	{P, {exit_status, _}} -> gen_tcp:close(S)
    end.

%% A node on a serial line: csp --uart=pty makes the pair and names the far
%% end, its console is routed to that uart (examples/uart_serv.csp), and the
%% link opens the far end. What a board's second uart would be, with nothing
%% plugged in. Skipped where the uart application is not on the code path.
uart_checks() ->
    case code:which(uart) of
	non_existing -> io:format("SKIP  uart: no uart application~n");
	_ -> uart_checks1()
    end.

uart_checks1() ->
    flush(),
    Node = open_port({spawn_executable, csp_exe()},
		     [{args, ["-i", "--no-eeprom", "--exit-on-eof", "-e", "/tmp/candid_none.db",
			      "--uart=pty", tree("tests/dump/node.csp"),
			      tree("examples/uart_serv.csp")]},
		      use_stdio, stderr_to_stdout, {line, 256}, exit_status]),
    Far = receive {Node, {data, {eol, "uart 0: " ++ P}}} -> P
	  after 3000 -> none
	  end,
    expect("csp --uart=pty names the far end", Far =/= none, Far),
    {ok, T} = csp_cmd:target(Far),
    {ok, L} = csp_link:open(T, csp_exe(), []), track(L),
    Said = link_said(""),
    expect("a node on a serial line: its program is read",
	   string:find(Said, "+ the patch running") =/= nomatch, Said),
    csp_link:pause(L),
    csp_link:tick(L),
    {C1, P1} = node_cycle(),
    csp_link:step(L, 3),
    {C2, P2} = node_cycle(),
    expect("and it steps and reads over the line",
	   C1 =/= none andalso C2 =:= C1 + 3 andalso
	   maps:get("b.N", P2) =:= (maps:get("b.N", P1) + 6) band 255,
	   {C1, C2, P1, P2}),
    csp_link:close(L),
    port_command(Node, "/quit\n"),
    receive {Node, {exit_status, _}} -> ok after 2000 -> ok end.

%% What the link said, up to what it says of the program; the lines before
%% it -- reading, what the node is -- go with it.
link_said(Last) ->
    receive
	{csp_link, Text} ->
	    T = lists:flatten(Text),
	    case string:find(T, "declarations") =/= nomatch orelse
		string:find(T, "not") =/= nomatch of
		true -> lists:flatten([Last, "\n", T]);
		false -> link_said(lists:flatten([Last, "\n", T]))
	    end
    after 3000 -> Last
    end.

node_state() ->
    receive
	{csp_state, _, Vals} -> maps:from_list(Vals)
    after 3000 -> #{}
    end.

%% The last state, once they stop coming: a step is asked about until done.
%% What a closed link said and nobody read: left, a later link_said/1 would
%% take it for its own.
drain_link() ->
    receive
	{csp_link, _} -> drain_link();
	{csp_program, _, _} -> drain_link();
	{csp_out, _} -> drain_link()
    after 300 -> flush()
    end.

%% Step one cycle at a time until a dump says T fired: {before, that one}.
until_fired(_L, P, 0) -> {P, P};
until_fired(L, P, N) ->
    timer:sleep(20),
    csp_link:step(L, 1),
    {_, Q} = node_cycle(),
    case maps:get("T.fired", Q, 0) of
	1 -> {P, Q};
	_ -> until_fired(L, Q, N - 1)
    end.

node_cycle() ->
    receive
	{csp_state, C, Vals} -> node_cycle({C, maps:from_list(Vals)})
    after 3000 -> {none, #{}}
    end.

node_cycle(Last) ->
    receive
	{csp_state, C, Vals} -> node_cycle({C, maps:from_list(Vals)})
    after 300 -> Last
    end.

analog_checks() ->
    Cpx = tree("examples/cpx_ball.csp"),
    case filelib:is_regular(Cpx) of
	false -> io:format("skip  analog (no cpx_ball.csp)~n");
	true ->
	    {ok, A} = candyspeak:parse(Cpx),
	    Ws = candid:widgets(A),
	    expect("analog in becomes a slider with the declared width",
		   lists:member({slider, "Light", 10}, Ws), Ws),
	    expect("port 9 becomes a pixel",
		   lists:member({pixel, "P0", 16}, Ws), Ws)
    end,
    expect("rgb565 decodes the strip",
	   lists:flatten(candid:rgb565(16#F800)) =:= "rgb(255,0,0)" andalso
	   lists:flatten(candid:rgb565(16#001F)) =:= "rgb(0,0,255)",
	   {candid:rgb565(16#F800), candid:rgb565(16#001F)}).

%% No widgets to poke: open the link, tick it, and watch the lamps move.
traffic_check() ->
    F = tree("examples/traffic.csp"),
    case filelib:is_regular(F) of
	false -> io:format("skip  traffic (not found)~n");
	true ->
	    {ok, L} = csp_link:open(csp_exe(), [F]), track(L),
	    Seen = tick_collect(L, 40, []),
	    csp_link:close(L),
	    timer:sleep(300),
	    expect("timer-driven program changes with no input",
		   length(lists:usort(Seen)) > 1, lists:usort(Seen))
    end.

tick_collect(_L, 0, Acc) -> Acc;
tick_collect(L, N, Acc) ->
    csp_link:tick(L),
    Acc1 = receive
	       {csp_state, _, Vals} ->
		   [[{K, V} || {K, V} <- Vals,
			       lists:member(K, ["Red","Yellow","Green"])] | Acc]
	   after 300 -> Acc
	   end,
    tick_collect(L, N - 1, Acc1).

%% A file of candyspeak's tree: the Makefile exports CANDYSPEAK.
tree(P) ->
    filename:join(os:getenv("CANDYSPEAK", filename:join(os:getenv("HOME"),
							"work/candyspeak")), P).

csp_exe() ->
    case os:getenv("CSP_EXE") of
	false -> tree("csp");
	Path  -> Path
    end.

latch_file() ->
    F = "demo/latch.csp",
    case filelib:is_regular(F) of true -> F; false -> "demo/gate.csp" end.

%% The chooser's event is created first, before any switch.
%% The chooser's: the first event after its select -- the log's pane makes
%% events of its own, in its own process, before or after.
first_event() ->
    After = lists:dropwhile(fun(X) -> X =/= "createElement select" end,
			    calls()),
    [Id | _] = [list_to_integer(string:trim(string:prefix(X, "event ")))
		|| X <- After, lists:prefix("event ", X)],
    Id.

log_check() ->
    Bad = "/tmp/csp_log_bad.csp",
    ok = file:write_file(Bad, "#digital A in 2\nA = = 1\n"),
    flush(),
    P1 = track_panel(spawn(fun() -> candid:run(fake_ws, "panel", Bad) end)),
    timer:sleep(?SETTLE),
    Said = [X || X <- calls(), lists:prefix("createTextNode", X)],
    expect("a parse error is in the log, its token as written",
	   lists:member("createTextNode " ++ Bad ++
			":2: syntax error before: '='", Said), Said),
    P1 ! stop,
    Good = "/tmp/csp_log_good.csp",
    ok = file:write_file(Good, "#digital A in 2\n#digital L out 8\nL = A\n"),
    P2 = track_panel(spawn(fun() -> candid:run(fake_ws, "panel", Good) end)),
    timer:sleep(?SETTLE),
    P2 ! {notify, 0, local, "Nope=1"},
    timer:sleep(?SETTLE),
    Csp = [X || X <- calls(), string:find(X, "Nope") =/= nomatch],
    expect("what csp says of a set goes to the log",
	   lists:member("createTextNode Error: variable Nope is not declared",
			Csp), Csp),
    P2 ! stop,
    timer:sleep(300).

%% One batched call per tick, not one fillRect per trace: the column is handed
%% to a painter function created once in the browser. See candid:painter/1 --
%% wse:set/4 is rsync, so the old shape cost a round trip per trace per tick.
samples(L) -> [X || X <- L, lists:prefix("ASYNC cast call", X)].

%% A keypad: the group's name lists the keys (buttons=) and the grid
%% (layout=); group= on a key puts it in too, after the listed ones. The pad
%% stands where its first key would have been, and the rest are rows.
keypad_check() ->
    F = "/tmp/csp_keypad_panel.csp",
    ok = file:write_file(F, "#digital L out 13\n"
			 "#digital K1 in pullup 2\n#digital K2 in pullup 3\n"
			 "#digital K3 in pullup 4\n#digital K4 in pullup 5\n"
			 "#annotate panel K4 group=keys\n"
			 "#annotate panel keys kind=keypad buttons=\"K2,K1,K3\" "
			 "layout=\"2x2\"\n"
			 "#annotate panel L group=out\n"),
    {ok, A} = candyspeak:parse(F),
    R = candid:rows(A),
    Shape = [case X of
		 {keypad, #{id := Id, cols := C, keys := Ks}} ->
		     {Id, C, [N || {{_, N, _}, _} <- Ks]};
		 {{_, N, _}, _} -> N;
		 {group, #{id := Id, rows := Rs}} ->
		     {Id, [N || {{_, N, _}, _} <- Rs]}
	     end || X <- R],
    expect("kind=keypad: listed keys in order, group= after them, 2 columns, "
	   "in the place of its first key; a group of no kind is rows",
	   Shape =:= [{"out", ["L"]}, {"keys", 2, ["K2", "K1", "K3", "K4"]}],
	   Shape),
    %% A line copied and not changed: the button it was meant for has nothing.
    G = "/tmp/csp_keypad_warn.csp",
    ok = file:write_file(G, "#digital K1 in 2\n#digital K2 in 3\n"
			 "#analog T:8 in 4\n#digital K4 in 5\n"
			 "#annotate panel K1 kind=push group=kp\n"
			 "#annotate panel K1 kind=push group=kp\n"
			 "#annotate panel K2 color=red color=green\n"
			 "#annotate panel K4 kind=push group=other\n"
			 "#annotate panel kp kind=keypad "
			 "buttons=\"K1,T,K4,K9\"\n"),
    {ok, B} = candyspeak:parse(G),
    Said = said(fun() -> candid:warn_annotations(B), candid:rows(B) end),
    expect("said again, replaced, left out and why, listed in another group",
	   Said =:= ["panel: line 6: K1: kind=push said again",
		     "panel: line 6: K1: group=kp said again",
		     "panel: line 7: K2: color=green replaces color=red",
		     "panel: kp: T left out, it is a slider and a keypad "
		     "takes a push or a toggle (kind=push)",
		     "panel: kp: K9 left out, there is no such widget",
		     "panel: kp: K4 is listed in buttons= but says group=other"],
	   Said).

%% falling(B) on a pin: the half the rules read is state, the sample an input
%% (B_s), and an edge is between them. And a shift past 31 bits of an
%% unsigned 32 bit variable is its 32 bit word, not a free variable.
%% A program as candid is to hold it (candid_file): line by line, a rule
%% that is off marked on its line, from disk or a node, saved under a name,
%% and the tabs of a workspace.
file_check() ->
    N = candid_file:new(),
    expect("file: a new one has no name and may be edited",
	   {candid_file:label(N), maps:get(mode, N)} =:= {"new", edit},
	   candid_file:label(N)),
    {ok, D} = candid_file:load({disk, "demo/lock.csp"}),
    {ok, Src} = file:read_file("demo/lock.csp"),
    expect("file: from disk, named by its path, its text as read",
	   candid_file:label(D) =:= "lock.csp" andalso
	       candid_file:text(D) =:= {ok, binary_to_list(Src)},
	   candid_file:label(D)),
    Prog = "#digital B in 2\n#digital Led out 13\n"
	"Led = 1 ? B\nLed = 0 ? !B\n",
    Rom = fun(C) -> <<"JAM\n", 0:(50 * 8), C:16, "rest">> end,
    Dumps = [{rom, Rom(16#abcd)}, {patch, <<1, 2, 3>>}],
    L = candid_file:from_node("10.0.0.5:4000", Prog, Dumps),
    expect("file: the rules numbered as csp numbers them, by line",
	   candid_file:rules(L) =:= {ok, [{1, 3, "Led = 1 ? B", false},
					  {2, 4, "Led = 0 ? !B", false}]},
	   candid_file:rules(L)),
    {ok, L1, S1} = candid_file:disable(L, 2),
    {ok, L2, S2} = candid_file:add(L1, "Led = 0 ? B && !B"),
    {ok, L3, S3} = candid_file:edit(L2, candid_file:source(L2) ++
					"Led = 1 ? !B && B\n"),
    expect("file: live, what is done is what is sent, the mark stays put",
	   {S1, S2, S3} =:= {["#disable 2"], ["Led = 0 ? B && !B"],
			     ["Led = 1 ? !B && B"]} andalso
	       candid_file:text(L3) =:= {ok, Prog ++ "Led = 0 ? B && !B\n"
					 "Led = 1 ? !B && B\n#disable 2\n"} andalso
	       candid_file:label(L3) =:= "10.0.0.5:4000 *",
	   {S1, S2, S3, candid_file:text(L3)}),
    expect("file: live, only the end may grow",
	   candid_file:edit(L1, "x\n" ++ Prog) =:= {error, patch_mode} andalso
	       candid_file:disable(L, 9) =:= {error, {no_such_rule, 9}},
	   nomatch),
    E = (candid_file:new())#{lines := maps:get(lines, L1)},
    {ok, E1, []} = candid_file:edit(E, "#digital B in 2\n#digital Led out 13\n"
				    "Led = 0 ? B\nLed = 1 ? B\nLed = 0 ? !B\n"),
    expect("file: a line put in above renumbers, the mark follows its line",
	   candid_file:text(E1) =:= {ok, candid_file:source(E1) ++
					 "#disable 3\n"},
	   candid_file:text(E1)),
    expect("file: the same image and patch is the program already held",
	   candid_file:same_image(L, Dumps) andalso
	       not candid_file:same_image(L, [{rom, Rom(16#abcd)}]) andalso
	       not candid_file:same_image(L, [{rom, Rom(16#1234)},
					       {patch, <<1, 2, 3>>}]) andalso
	       not candid_file:same_image(D, Dumps),
	   nomatch),
    Lst = candid_file:from_node("n", "#digital B in 2\n"
				"Led = 1 ? B\nLed = 0 ? !B\n#disable 2\n", []),
    expect("file: a rule the node has off, listed in #disable, is off here too",
	   candid_file:rules(Lst) =:= {ok, [{1, 2, "Led = 1 ? B", false},
					    {2, 3, "Led = 0 ? !B", true}]},
	   candid_file:rules(Lst)),
    Esp = <<"JAM\n", 0:(52 * 8), 16#abcd:16, "rest">>,
    expect("file: a node's floats read as the node says (/dump info): an "
	   "image's are IEEE on every node",
	   {maps:get(float, maps:get(image, L)),
	    maps:get(float, maps:get(image, candid_file:from_node(
					     "esp", Prog, [{rom, Esp},
							   {info, #{float => ieee}}])))}
	   =:= {fixpoint, ieee},
	   maps:get(image, L)),
    Tmp = filename:join(os:getenv("TMPDIR", "/tmp"), "candid_file_test.csp"),
    {ok, S} = candid_file:save(L3, Tmp),
    {ok, Back} = candid_file:load({disk, Tmp}),
    {ok, Saved} = file:read_file(Tmp),
    file:delete(Tmp),
    expect("file: a node's file saved gets a name, stays the node's, and "
	   "loads with its marks",
	   candid_file:label(S) =:= "candid_file_test.csp" andalso
	       candid_file:live(S) andalso
	       {ok, binary_to_list(Saved)} =:= candid_file:text(L3) andalso
	       candid_file:rules(Back) =:= candid_file:rules(L3),
	   candid_file:rules(Back)),
    W0 = candid_file:workspace(),
    L4 = candid_file:from_node("10.0.0.5:4000", "", Dumps),
    W = lists:foldl(fun(F, Acc) -> candid_file:open(Acc, F) end, W0,
		    [D, L, N, L4]),
    expect("workspace: one tab a device, the last opened active",
	   [candid_file:label(F) || F <- candid_file:files(W)] =:=
	       ["lock.csp", "new", "10.0.0.5:4000"] andalso
	       candid_file:active(W) =:= L4,
	   [candid_file:label(F) || F <- candid_file:files(W)]),
    W2 = candid_file:close(W, maps:get(id, L4)),
    expect("workspace: closing the active tab makes the one before it active",
	   candid_file:active(W2) =:= N, candid_file:active(W2)).

%% The tabs: one a file open, going to a node's connects to the node, going
%% back to a file's goes back to a csp of our own, and the last one stays.
tab_check() ->
    {ok, D} = candid_file:load({disk, "demo/lock.csp"}),
    Dev = "10.0.0.5:4000",
    L = candid_file:from_node(Dev, "#digital B in 2\n", []),
    Ws = candid_file:open(candid_file:open(candid_file:workspace(), D), L),
    Side = #{ws => Ws, chat => undefined},
    Ts = candid:tabs(Side),
    expect("tabs: one a file, the node's live and the one shown",
	   [{maps:get(label, T), maps:get(live, T), maps:get(active, T)}
	    || T <- Ts] =:= [{"lock.csp", false, false}, {Dev, true, true}],
	   Ts),
    {go, F1, S1} = candid:tab_event("tab=" ++
					integer_to_list(maps:get(id, D)), Side),
    T1 = candid:target_text(),
    {go, F2, _} = candid:tab_event("tab=" ++
				       integer_to_list(maps:get(id, L)), S1),
    T2 = candid:target_text(),
    expect("tabs: a file's runs here, a node's connects to the node",
	   {F1, T1, F2, T2} =:= {"demo/lock.csp", "", candid:node_file(Dev), Dev},
	   {F1, T1, F2, T2}),
    W1 = candid_file:close(Ws, maps:get(id, L)),
    expect("tabs: a close is the tab's to answer, and a tab gone is nothing",
	   candid:tab_event("close=" ++ integer_to_list(maps:get(id, D)),
			    Side#{ws := W1}) =:= {close, maps:get(id, D),
						   Side#{ws := W1}} andalso
	   candid:tab_event("close=" ++ integer_to_list(maps:get(id, L)),
			    Side#{ws := W1}) =:= none, nomatch),
    erase(candid_target), erase(candid_target_text),
    %% connect...: the TCP addresses connected to are kept, the last first,
    %% five of them; a serial port is not one.
    application:unset_env(candid, {pref, tcp_recent}),
    [candid:remember_tcp(A) || A <- ["10.0.0.5:4000", "/dev/ttyACM0", "host:15555 rom",
                                     "10.0.0.5:4000", "a:1", "b:2", "c:3", "d:4"]],
    Rec = candid:recent_tcp(),
    Cs = candid:connect_choices(),
    expect("connect: the last TCP addresses kept, newest first, five; offered after "
           "our own csp",
           Rec =:= ["d:4", "c:3", "b:2", "a:1", "10.0.0.5:4000"] andalso
           element(2, hd(Cs)) =:= "local" andalso
           [T || {_, T} <- Cs, lists:member(T, Rec)] =:= Rec, {Rec, Cs}),
    application:unset_env(candid, {pref, tcp_recent}).

%% Without a file the panel starts on an empty tab, which a file opened
%% takes the place of; save as gives a tab a name; the views are kept for
%% the next start, and a place they cannot be kept in is no crash.
save_check() ->
    Since = fun(C) -> lists:nthtail(length(C), calls()) end,
    %% the chooser's event and the bar's, the first two after the dock's
    Events = fun(Cs0) ->
		     Cs = lists:dropwhile(fun(X) -> X =/= "createElement select"
					  end, Cs0),
		     [Sel, Bar | _] = [list_to_integer(string:trim(
							 string:prefix(X, "event ")))
				       || X <- Cs, lists:prefix("event ", X)],
		     {Sel, Bar}
	     end,
    Tabs = fun(Cs) -> [X || X <- Cs, X =:= "createTextNode new" orelse
				 X =:= "createTextNode gate.csp" orelse
				 X =:= "createTextNode saved_new.csp"] end,
    flush(),
    C0 = calls(),
    P1 = track_panel(spawn(fun() -> candid:run(fake_ws, "panel") end)),
    timer:sleep(?SETTLE),
    New0 = Since(C0),
    T0 = Tabs(New0),
    {Sel1, _} = Events(New0),
    C1 = calls(),
    P1 ! {notify, Sel1, local, filename:absname("demo/gate.csp")},
    timer:sleep(?SETTLE),
    T1 = Tabs(Since(C1)),
    %% the tab, then the button `new'
    expect("save: an empty tab to start, a file opened takes its place",
	   T0 =:= ["createTextNode new", "createTextNode new"] andalso
	       T1 =:= ["createTextNode gate.csp", "createTextNode new"],
	   {T0, T1}),
    P1 ! stop,
    timer:sleep(300),
    C2 = calls(),
    P2 = track_panel(spawn(fun() -> candid:run(fake_ws, "panel") end)),
    timer:sleep(?SETTLE),
    {_, B2} = Events(Since(C2)),
    Tmp = filename:join(os:getenv("TMPDIR", "/tmp"), "saved_new"),
    file:delete(Tmp ++ ".csp"),
    C3 = calls(),
    P2 ! {notify, B2, local, "saveas=" ++ Tmp},
    timer:sleep(?SETTLE),
    T2 = Tabs(Since(C3)),
    Saved = file:read_file(Tmp ++ ".csp"),
    file:delete(Tmp ++ ".csp"),
    expect("save: save as writes it (the starter program), .csp added, and the tab is named so",
	   Saved =:= {ok, list_to_binary(candid_file:source(candid_file:starter()))}
	   andalso T2 =:= ["createTextNode saved_new.csp"],
	   {Saved, T2}),
    Kept = filename:join(os:getenv("TMPDIR", "/tmp"), "candid_settings_test"),
    file:delete(Kept),
    os:putenv("CANDID_SETTINGS", Kept),
    P2 ! {notify, B2, local, "theme=light"},
    timer:sleep(?SETTLE),
    K = file:consult(Kept),
    os:putenv("CANDID_SETTINGS", "/nonexistent/dir/settings"),
    P2 ! {notify, B2, local, "theme=dark"},
    timer:sleep(?SETTLE),
    Alive = is_process_alive(P2),
    os:putenv("CANDID_SETTINGS", "/dev/null"),
    file:delete(Kept),
    expect("save: the views kept as they are set; not kept is no crash",
	   element(1, K) =:= ok andalso
	       lists:member({theme, light}, element(2, K)) andalso Alive,
	   {K, Alive}),
    %% The chat writes a program open in a tab and loads it: the tab is read
    %% again, so save writes the chat's program, not the one first read.
    Chatted = filename:join(os:getenv("TMPDIR", "/tmp"), "chatted.csp"),
    V1 = <<"#digital A in 2\n#digital L out 13\nL = A\n">>,
    V2 = <<"#digital A in 2\n#analog L:8 out 13\nL = A * 7\n">>,
    ok = file:write_file(Chatted, V1),
    {Sel2, _} = Events(Since(C2)),
    C5 = calls(),
    P2 ! {notify, Sel2, local, Chatted},
    timer:sleep(?SETTLE),
    _ = Since(C5),
    ok = file:write_file(Chatted, V2),
    C6 = calls(),
    Ref = make_ref(),
    P2 ! {chat_tool, self(), Ref, <<"load_file">>, #{<<"file">> => list_to_binary(Chatted)}},
    receive {Ref, _} -> ok after 2000 -> ok end,
    timer:sleep(?SETTLE),
    {_, B3} = Events(Since(C6)),
    P2 ! {notify, B3, local, "save"},
    timer:sleep(?SETTLE),
    AfterSave = file:read_file(Chatted),
    file:delete(Chatted),
    expect("save: a program the chat loaded is saved as the chat wrote it",
	   AfterSave =:= {ok, V2}, AfterSave),
    %% The file dialogs open where the last one was left, next run too --
    %% and not in a directory that has gone since.
    Here = filename:join(os:getenv("TMPDIR", "/tmp"), "candid_dir_test"),
    ok = filelib:ensure_dir(filename:join(Here, "x")),
    os:putenv("CANDID_SETTINGS", Kept),
    application:unset_env(candid, {pref, dir}),
    candid:remember_dir(filename:join(Here, "prog.csp")),
    application:unset_env(candid, {pref, dir}),          % as a new run would
    Again = candid:open_dir(),
    ok = file:write_file(Kept, "{dir, \"/nonexistent/gone\"}.\n"),
    Gone = candid:open_dir(),
    os:putenv("CANDID_SETTINGS", "/dev/null"),
    application:unset_env(candid, {pref, dir}),
    file:delete(Kept),
    expect("open: the dialog starts where the last file was, next run too",
	   Again =:= Here andalso Gone =/= "/nonexistent/gone", {Again, Gone}),
    P2 ! stop,
    timer:sleep(300).

%% One cycle a tick, counted from 1; a line after `//' in the chat goes to
%% csp as it is and what it says comes back, but not one that would take
%% the panel's link or its stepping away.
direct_check() ->
    flush(),
    C0 = calls(),
    P = track_panel(spawn(fun() -> candid:run(fake_ws, "panel",
					      "demo/gate.csp") end)),
    timer:sleep(?SETTLE),
    Cycles = [N || X <- lists:nthtail(length(C0), calls()),
		   string:find(X, "\"cycle ") =/= nomatch,
		   {N, _} <- [string:to_integer(
				string:prefix(lists:nth(2, string:split(X, "\"cycle ")),
					      ""))]],
    %% shown on the tick, so a number can be shown twice; none skipped
    D = lists:usort(Cycles),
    expect("direct: a cycle a tick, from 1",
	   length(D) > 3 andalso hd(D) =< 1 andalso
	       lists:last(D) - hd(D) =:= length(D) - 1,
	   Cycles),
    P ! {chat_direct, self(), "/quit"},
    Refused = receive {chat_out, R} -> R after 1000 -> none end,
    P ! {chat_direct, self(), "/list"},
    timer:sleep(?SETTLE),
    Said = direct_said([]),
    expect("direct: /quit refused, /list answered",
	   lists:prefix("not sent", Refused) andalso
	       lists:any(fun(L) -> string:find(L, "Led") =/= nomatch end, Said),
	   {Refused, Said}),
    P ! stop,
    timer:sleep(300).

%% A key pressed and let go inside one tick is still a press: lock.csp takes
%% a key on falling(K), and the edge must survive both values arriving
%% before the cycle runs.
click_check() ->
    flush(),
    {ok, L} = csp_link:open(csp_exe(), ["demo/lock.csp"]), track(L),
    timer:sleep(300),
    csp_link:tick(L),
    timer:sleep(100),
    csp_link:set(L, "K1", 0),
    csp_link:set(L, "K1", 1),
    csp_link:tick(L),
    timer:sleep(100),
    csp_link:set(L, "K5", 0),
    csp_link:tick(L),
    timer:sleep(100),
    csp_link:set(L, "K5", 1),
    csp_link:tick(L),
    timer:sleep(300),
    Codes = click_codes([]),
    csp_link:close(L),
    timer:sleep(250),
    expect("click: a key pressed and let go in one tick is taken, as is "
	   "one held over a tick", lists:member(16#3135, Codes), Codes).

click_codes(Acc) ->
    receive
	{csp_state, _, Vs} -> click_codes([V || {"Code", V} <- Vs] ++ Acc);
	{csp_fired, _, _} -> click_codes(Acc);
	{csp_clock, _, _} -> click_codes(Acc);
	{csp_out, _} -> click_codes(Acc);
	{csp_link, _} -> click_codes(Acc)
    after 0 -> Acc
    end.

direct_said(Acc) ->
    receive {chat_out, L} -> direct_said([L | Acc])
    after 0 -> lists:reverse(Acc)
    end.

%% The rungs as a picture (csp_ladder), the same for both renderers: every
%% contact and coil a box by its id, a click finds the contact under it, the
%% classes colour it, and a row out of its block is dimmed whole.
ladder_check() ->
    {ok, Ast} = candyspeak:parse("demo/knappar.csp"),
    Rules = csp_code:rules(Ast),
    M = #{cw => 8, ch => 16},
    L = csp_ladder:layout(Rules, ladder, M),
    Boxes = maps:from_list([{Id, {X, Y, W, H}}
			    || {box, Id, _, X, Y, W, H, _, _, _}
				   <- tuple_to_list(maps:get(pieces, L))]),
    Want = ["k1", "k1_0", "k1_1", "k1_2", "k2", "k2_0", "k3", "k3_0", "k3_1",
	    "k3_2", "x1", "x2", "x3"],
    expect("ladder: a box for every contact and coil, and every rule's switch",
	   lists:sort(maps:keys(Boxes)) =:= Want, maps:keys(Boxes)),
    Mid = fun(Id) -> {X, Y, W, H} = maps:get(Id, Boxes),
		     {X + W div 2, Y + H div 2} end,
    {Cx, Cy} = Mid("k1_1"),
    {Kx, Ky} = Mid("k1"),
    expect("ladder: a click finds the contact under it, not the coil",
	   {csp_ladder:hit(L, Cx, Cy), csp_ladder:hit(L, Kx, Ky)} =:=
	       {"ct=k1_1", none},
	   {csp_ladder:hit(L, Cx, Cy), csp_ladder:hit(L, Kx, Ky)}),
    {_, Y0} = Mid("k1_0"), {_, Y1} = Mid("k1_1"), {_, Y2} = Mid("k3_1"),
    {_, Y3} = Mid("k3_2"),
    expect("ladder: an OR stacks its branches, an AND runs across",
	   Y0 < Y1 andalso Y2 =:= Y3, {Y0, Y1, Y2, Y3}),
    Col = #{true => "#3f3", fired => "#fb3", next => "#fb3", block => "#bdf",
	    want => "#4af", unwant => "#f55"},
    {L1, Rest, Ch} = csp_ladder:set(L, ["k1_0", "ct t", "sv_B1", "sgt"]),
    Ops0 = csp_ladder:ops(L, Col),
    Ops1 = csp_ladder:ops(L1, Col),
    expect("ladder: a class changes the picture, another id is given back",
	   Ch andalso Rest =:= ["sv_B1", "sgt"] andalso Ops0 =/= Ops1,
	   {Ch, Rest}),
    {L2, _, _} = csp_ladder:set(L, ["r1", "rw off"]),
    Texts = fun(Ls) -> [C || {text, _, _, "B1", C, _} <- csp_ladder:ops(Ls, Col)] end,
    expect("ladder: a row out of its block is dimmed whole",
	   hd(Texts(L2)) =/= hd(Texts(L)) andalso
	       lists:last(Texts(L2)) =:= lists:last(Texts(L)),
	   {Texts(L), Texts(L2)}),
    {Xx, Xy} = Mid("x2"),
    expect("ladder: a click on a rule's box switches it",
	   csp_ladder:hit(L, Xx, Xy) =:= "dis=2", csp_ladder:hit(L, Xx, Xy)),
    {L3, _, _} = csp_ladder:set(L, ["r1", "rw dis", "x1", "xoff"]),
    {L4, _, _} = csp_ladder:set(L, ["x1", "xon"]),
    Box1 = fun(Ls) -> [R || R = {rect, _, _, W, H, _, _, _, _} <- csp_ladder:ops(Ls, Col),
			    W =:= H, W < 16] end,
    expect("ladder: a rule switched off is dimmed, its box empty, not dimmed",
	   hd(Texts(L3)) =/= hd(Texts(L)) andalso
	       length(Box1(L4)) =:= length(Box1(L3)) + 1,
	   {Box1(L3), Box1(L4)}).

edge_model_check() ->
    F = "/tmp/csp_edge_model.csp",
    ok = file:write_file(F, "#digital B in pullup 2\n#variable N:8\n"
			 "#variable Code:32\n"
			 "N = N + 1 ? falling(B)\n"
			 "Code = (Code << 8) | 0x31 ? rising(B)\n"),
    Sh = candyspeak_varp:varp_cmd(),
    Ask = fun(P) ->
		  {ok, M = #{name := N}} =
		      candyspeak_varp:model(F, [{reach, P}, {params, fixed}]),
		  {M, candyspeak_varp:prove(M, "--property " ++ N ++ "_reach",
					    10, 30, Sh)}
	  end,
    {M, R} = Ask("N' == 2"),
    Bs = case R of
	     {found, _, Rows} -> [proplists:get_value("B", Row) || Row <- Rows];
	     _ -> R
	 end,
    expect("falling(B): a pin at rest at 1 falls twice by step 3, and "
	   "Code is modelled",
	   maps:get(free, M) =:= [] andalso Bs =:= [1, 0, 1, 0], {R, M}),
    %% Walking it, the panel shows the pin as the person set it: the sample
    %% that comes in, B_s, under the pin's own name.
    {found, _, BRows} = R,
    Look = csp_code:look(#{trace => {BRows, M}, look => 0, states => []}),
    expect("a walked cycle shows a pin as it was set, and the step it is",
	   maps:get(step, Look) =:= 1 andalso
	       maps:get("B", maps:get(values, Look)) =:=
	       proplists:get_value("B_s", lists:nth(2, BRows)),
	   {Look, lists:sublist(BRows, 2)}),
    {_, R2} = Ask("Code == 0x31313131"),
    expect("four rises shift four 0x31 into Code",
	   element(1, R2) =:= found, R2).

%% What F prints, line by line.
said(F) ->
    Old = group_leader(),
    Cap = spawn(fun() -> capture([]) end),
    group_leader(Cap, self()),
    try F() after group_leader(Old, self()) end,
    Cap ! {done, self()},
    receive {said, Text} -> string:lexemes(Text, "\n") end.

capture(Acc) ->
    receive
	{io_request, From, Ref, {put_chars, Enc, Cs}} ->
	    From ! {io_reply, Ref, ok},
	    capture([unicode:characters_to_list(Cs, Enc) | Acc]);
	{io_request, From, Ref, {put_chars, Enc, M, F, A}} ->
	    From ! {io_reply, Ref, ok},
	    capture([unicode:characters_to_list(apply(M, F, A), Enc) | Acc]);
	{done, Pid} -> Pid ! {said, lists:append(lists:reverse(Acc))}
    end.

%% A button sends 1 pressed and 0 let go, pullup or pulldown alike; one
%% declared invert is the other way, and rests at 1.
pullup_check() ->
    F = "/tmp/csp_pullup_panel.csp",
    ok = file:write_file(F, "#digital K in pullup 2\n#digital J in pulldown 3\n"
			 "#digital I in pullup invert 4\n"
			 "#annotate panel K kind=push\n"
			 "#annotate panel J kind=push\n"
			 "#annotate panel I kind=push\n"),
    {ok, A} = candyspeak:parse(F),
    L = candid:looks(A),
    expect("an inverted input's look rests at 1, pullup and pulldown have no idle",
	   maps:get(idle, maps:get("I", L), 0) =:= 1 andalso
	   not maps:is_key(idle, maps:get("K", L)) andalso
	   not maps:is_key(idle, maps:get("J", L)), L),
    Before = calls(),
    _ = candid_wse:panel(fake_ws, root,
			 #{rows => [{{push, N, 1}, maps:get(N, L)} || N <- ["K", "J", "I"]],
			   pixels => [], plots => [], traces => []}),
    New = calls() -- Before,
    Has = fun(T) -> lists:any(fun(C) -> string:find(C, T) =/= nomatch end, New) end,
    expect("a push sends 1 held and 0 released (K, J), an inverted one I=0 and I=1",
	   Has("'K=1'") andalso Has("'K=0'") andalso Has("'J=1'") andalso
	   Has("'J=0'") andalso Has("'I=0'") andalso Has("'I=1'"), New).

calls() ->
    wse_log ! {calls, self()},
    receive {calls, L} -> L after 1000 -> [] end.

expect(What, true, _)  -> io:format("ok    ~s~n", [What]);
expect(What, false, D) ->
    io:format("FAIL  ~s: ~p~n", [What, D]),
    %% halt/1 runs no `after' clause and no linked process's cleanup, so a
    %% csp started by this test would be left holding a pipe nobody closes --
    %% and --exit-on-eof does not help, because the VM never closes it. Every
    %% link opened here is registered; close them before going.
    close_links(),
    halt(1).

%% Links opened by the test, so a failure can still take them down. A process
%% dictionary rather than an argument: expect/3 is called from a dozen places
%% and none of them should have to carry the bookkeeping.
track(L) ->
    put(links, [L | get_or([])]),
    L.

%% The panel process owns a link of its own, so it has to come down too -- it
%% is sent `stop', which is what makes its csp_link send /quit.
track_panel(P) ->
    put(panels, [P | case get(panels) of undefined -> []; V -> V end]),
    P.

get_or(D) -> case get(links) of undefined -> D; V -> V end.

close_links() ->
    [catch (P ! stop) || P <- case get(panels) of undefined -> []; V -> V end],
    [catch csp_link:close(L) || L <- get_or([])],
    timer:sleep(400),          % give each one time to send /quit
    put(links, []),
    put(panels, []).

logger(Acc) ->
    receive
	{log, S}        -> logger([lists:flatten(S) | Acc]);
	{calls, From}   -> From ! {calls, lists:reverse(Acc)}, logger(Acc)
    end.

%% What lights caned's rungs in candid, from the code view's own state: a
%% contact by what it is now, a coil by csp's word that its rule fired, a
%% rung by whether its block is in force.
lights_check() ->
    F = "/tmp/csp_lights.csp",
    ok = file:write_file(F, "#variable x = 5\n#variable y = 0\n#digital R1 out 13\n"
                         "#states S1 S2\nR1 = 1 ? x > 3 && y > 1\n#in S2\n"
                         "R1 = 0 ? x > 1\n#end\n"),
    {ok, Ast} = candyspeak:parse(F, [sources]),
    V0 = csp_code:new({?MODULE, ui}, where, {Ast, F}, #{}, #{editor => true}),
    V1 = csp_code:refresh(V0, #{"x" => 5, "y" => 0, "R1" => 0, "State" => 1}),
    V = csp_code:fired(V1, [{"", F, 5}]),
    L = csp_code:lights(V),
    {ok, Toks, _} = candyspeak_scan:string("#define P x > 3\n#define Q y > 1\n"),
    {ok, [{define, _, _, X3}, {define, _, _, Y1}]} = candyspeak_parse:parse(Toks),
    Got = {L(5, {contact, X3}), L(5, {contact, Y1}), L(5, coil), L(5, row),
           L(7, row), L(7, coil), L(3, coil)},
    expect("lights: x > 3 holds, y > 1 not; rule 1 fired; #in S2 not in force",
           Got =:= {true, false, fired, on, off, none, none}, Got),
    V2 = csp_code:refresh(V1, #{"x" => 5, "y" => 0, "R1" => 0, "State" => 4}),
    Gates = {L(6, {gate, {in, ["S2"]}}), (csp_code:lights(V2))(6, {gate, {in, ["S2"]}}),
             (csp_code:lights(V2))(6, {gate, {'when', X3}})},
    expect("a block's head: #in S2 off in S1, on in S2; #when x > 3 on",
           Gates =:= {off, on, on}, Gates),
    %% The editor in the code view: what it saves is the panel's to do. It
    %% starts at the top; Space puts it on the first rung.
    Keys = fun(Ks, Vx) -> lists:foldl(fun(K, Vi) -> csp_code:control(Vi, {key, K}) end,
                                      Vx, Ks) end,
    Acts = fun(Vx) -> element(1, csp_code:actions(Vx)) end,
    Ve = Keys([$\s, new_rung] ++ "R1" ++ [enter] ++ "y > 7" ++ [enter, save], csp_code:control(V, "ladder")),
    expect("edit: a rung written and s: the file's text, for the panel to save",
           [T || {edit_save, T, _} <- Acts(Ve)] =:=
               [lists:flatten(["#variable x = 5\n#variable y = 0\n#digital R1 out 13\n"
                               "#states S1 S2\nR1 = 1 ? x > 3 && y > 1\nR1 = y > 7\n#in S2\n"
                               "R1 = 0 ? x > 1\n#end\n"])], Acts(Ve)),
    Vp0 = csp_code:new({?MODULE, ui}, where, {Ast, F}, #{}, #{access => patch, editor => true}),
    Vp = Keys([$\s, $-, new_rung] ++ "R1" ++ [enter] ++ "y > 7" ++ [enter, save],
              csp_code:control(csp_code:refresh(Vp0, #{}), "ladder")),
    expect("patch: what was added and switched, as lines and rules to send",
           [P || P = {patch, _, _} <- Acts(Vp)] =:= [{patch, ["R1 = y > 7"], [{true, 1}]}],
           Acts(Vp)),
    expect("a click on the canvas goes to the editor in edit mode",
           maps:get(ln, maps:get(ed, csp_code:control(Ve, "xy=0,0"))) > 0, nomatch),
    %% A module's body, written once and run per object: lit on an object's
    %% tab over that object's values, not on main's.
    Fm = "/tmp/csp_lights_obj.csp",
    ok = file:write_file(Fm, "#module Cnt\n#variable N = 0\nN = N + 1 ? N < 3\n#end\n"
                         "#variable G = 0\nG = 1 ? G < 9\n#Cnt c0\n#Cnt c1\n"),
    {ok, Am} = candyspeak:parse(Fm, [sources]),
    Vm = csp_code:refresh(csp_code:new({?MODULE, ui}, where, {Am, Fm}, #{}, #{editor => true}),
                          #{"G" => 4, "c0.N" => 1, "c1.N" => 5, "State" => 1}),
    {ok, Tm, _} = candyspeak_scan:string("#define P N < 3\n#define Q G < 9\n"),
    {ok, [{define, _, _, N3}, {define, _, _, G9}]} = candyspeak_parse:parse(Tm),
    Lm = fun(Tab) -> csp_code:lights(csp_code:control(Vm, "tab=" ++ integer_to_list(Tab))) end,
    Gm = [{(Lm(T))(3, {contact, N3}), (Lm(T))(6, {contact, G9})} || T <- [0, 1, 2]],
    expect("objects: main's rules lit on every tab, the module's body on an object's "
           "tab over that object's values",
           Gm =:= [{none, true}, {true, true}, {false, true}], Gm),
    Vo1 = csp_code:control(csp_code:control(Vm, "ladder"), "tab=0"),
    #{ehits := Ho} = Vo1,
    [{Xo, Yo} | _] = [{X + 1, Y + 1} || {X, Y, _, _, 8, open} <- Ho],
    Vo2 = csp_code:control(Vo1, lists:flatten(io_lib:format("xy=~w,~w", [Xo, Yo]))),
    Lo = csp_code:lights(Vo2),
    expect("an object's line opened by its arrow: its module's rungs under it, lit for it",
           [H || H = {_, _, _, _, {in, "c1", 3}, _} <- maps:get(ehits, Vo2)] =/= [] andalso
           {Lo({in, "c0", 3}, {contact, N3}), Lo({in, "c1", 3}, {contact, N3})} =:= {true, false},
           maps:get(ehits, Vo2)),
    %% A module an #import brought: its tab shows it in its own file, read
    %% only, and lit over the object's values; main's editor is kept.
    Fl = "/tmp/csp_tab_lib.csp",
    Fi = "/tmp/csp_tab_imp.csp",
    ok = file:write_file(Fl, "#module Cnt\n#variable N = 0\nN = N + 1 ? N < 3\n#end\n"),
    ok = file:write_file(Fi, "#variable G = 0\n#import \"csp_tab_lib.csp\"\n"
                         "G = 1 ? G < 9\n#Cnt c0\n#Cnt c1\n"),
    {ok, Ai} = candyspeak:parse(Fi, [sources]),
    Vi = csp_code:control(
           csp_code:refresh(csp_code:new({?MODULE, ui}, where, {Ai, Fi}, #{}, #{editor => true}),
                            #{"G" => 4, "c0.N" => 1, "c1.N" => 5, "State" => 1}),
           "ladder"),
    Vi1 = csp_code:control(Vi, "tab=2"),
    #{ed := Ei1} = Vi1,
    Vi2 = csp_code:control(Vi1, {keys, [$x]}),
    Vi3 = csp_code:control(Vi2, "tab=0"),
    expect("an imported module's tab: its own file, read only, lit for its object; "
           "main's editor back on main's tab",
           {maps:get(file, Ei1), maps:get(access, Ei1), maps:get(scope, Ei1),
            (csp_code:lights(Vi1))(3, {contact, N3}),
            maps:get(msg, maps:get(ed, Vi2)) =/= "",
            caned_doc:text(maps:get(doc, maps:get(ed, Vi2))) =:= caned_doc:text(maps:get(doc, Ei1)),
            maps:get(file, maps:get(ed, Vi3)), maps:get(scope, maps:get(ed, Vi3))}
           =:= {Fl, view, {module, "Cnt"}, false, true, true, Fi, all},
           {maps:get(file, Ei1), maps:get(access, Ei1), maps:get(scope, Ei1),
            (csp_code:lights(Vi1))(3, {contact, N3}), maps:get(msg, maps:get(ed, Vi2))}),
    %% An object's own state machine is among its values, by the state's name.
    Fs = "/tmp/csp_tab_state.csp",
    ok = file:write_file(Fs, "#module M\n#variable V = 0\n#states s1 s2\n"
                         "#in INIT\nState = s1\n#end\n#end\n#M m1\n#M m2\n"),
    {ok, As} = candyspeak:parse(Fs, [sources]),
    Vs0 = csp_code:new({?MODULE, ui}, where, {As, Fs}, #{}, #{}),
    _ = csp_code:refresh(csp_code:control(csp_code:control(Vs0, "ladder"), "tab=2"),
                         #{"State" => 1, "m1.State" => 3, "m2.State" => 4,
                           "m1.V" => 0, "m2.V" => 0}),
    Pt = get(painted),
    expect("an object's State in its tab, by name",
           lists:member({"v_State", "s2"}, Pt) orelse
           string:str(lists:flatten(io_lib:format("~p", [Pt])), "\"v_State\",\"s2\"") > 0, Pt),
    %% The browser's keys, by name through the key table, as the desktop's.
    Ki = #{code => 7},
    Kn = fun(N) -> candid_wse:event(Ki, {notify, 7, x, "key=" ++ N}) end,
    Ks = [Kn("left"), Kn("S-tab"), Kn("a"), Kn("C-z"), Kn("C-q")],
    expect("the browser's keys: a name to caned's command",
           Ks =:= [{code, {key, left}}, {code, {key, shift_tab}}, {code, {key, $a}},
                   {code, {key, undo}}, {code, {key, quit}}], Ks).

%% The code view's renderer, for csp_code:new/4 in a test: nothing drawn.
new(ui, where, _Tabs, _Spec) -> #{event => code}.
metrics(ui, _H) -> #{cw => 8, ch => 16}.
paint(ui, _H, _Cs, Ts) -> put(painted, Ts), ok.     % the texts, for a test
answer(ui, _H, _Cls, _Text, _Trace) -> ok.
shown(ui, _H, _On) -> ok.
rungs(ui, _H, _Mode, _I, _Tab, _Size) -> ok.
draw(ui, _H, _Ops) -> ok.
edit_status(ui, _H, _Text) -> ok.
see(ui, _H, _Y0, _Y1) -> ok.
