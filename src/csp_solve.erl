%%% The solver: what the program should do, written as lines, and varp's word
%%% on each -- in a pane of its own (csp_solve_wse, csp_solve_wx) beside the
%%% log and the chat.
%%%
%%% A line is a kind and a candyspeak condition about ONE CYCLE, as
%%% candyspeak_varp reads a reach: a name is what the cycle reads, X' what it
%%% leaves X at, rising() / falling() between two samples, A => B for !A || B.
%%%
%%%     assume     [LTE 1](K1, K2, K3)          holds in every cycle, taken
%%%     invariant  State == Night => !KitchenLight'     every cycle: proved, or
%%%                                                     a trace that breaks it
%%%     reach      State == Night && HallMotion         a run that gets there,
%%%                                                     or proved never
%%%     faults     2                            at most two of the program's
%%%                                             fault modes from here on
%%%
%%% `//' starts a comment; a blank line is nothing. The lines run in order,
%%% and an invariant proved holds for the lines after it: it is assumed
%%% there, which is what lets a later proof close (k-induction starts from
%%% any state; one the invariant rules out is not a start).
%%%
%%% A line with a trace is picked to show it: the panel gets {csp_solve,
%%% trace, T} and the code view walks it, replays it on csp. Closed, the
%%% panel gets {csp_solve, closed} and puts csp back as it was.
%%%
%%% Its own process, like the log and the chat: the lines live through every
%%% rebuild of the panel, which tells it the file to prove (file/2). The
%%% lines, the bound and the time belong to the program: another file
%%% picked puts its own back, the last twenty files' kept with the panel's
%%% settings (solver).

-module(csp_solve).

-export([start/2, file/2, world/2, toggle/1]).
-export([run/3, run/6, parse/1, queries/3]).          % the tests
-export([time_label/1]).                        % the panes

-define(K, 10).
-define(KS, [1, 2, 5, 10, 20, 50]).
-define(TIMEOUT, 60).                           % seconds, each varp run
-define(TIMEOUTS, [60, 300, 600, 1200, 3600, 86400]).
-define(QUERIES, 20).                           % files whose lines are kept

%% U is the pane's renderer, {Module, Handle}; Panel gets the traces.
start(U, Panel) ->
    spawn_link(fun() -> init(U, Panel) end).

%% The program the lines are about. What was found for the last one goes.
file(undefined, _File) -> ok;
file(S, File) -> S ! {file, File}, ok.

%% The simulation candid runs beside it, or none: the world a proof is made
%% in (candyspeak_varp's `{sim, File}'), as the bar's sim group has it.
world(undefined, _Sim) -> ok;
world(S, Sim) -> S ! {world, Sim}, ok.

toggle(undefined) -> ok;
toggle(S) -> S ! toggle, ok.

init(U, Panel) ->
    Pane = cui(U, pane, ["solver", ?KS, ?K, ?TIMEOUTS, ?TIMEOUT]),
    loop(#{ui => U, pane => Pane, panel => Panel, shown => false,
	   file => none, world => none, results => [], worker => none,
	   queries => queries()}).

cui({M, H}, F, A) -> apply(M, F, [H | A]).

pui(#{ui := U, pane := P}, F, A) -> cui(U, F, [P | A]).

loop(S = #{ui := {M, _}, pane := Pane}) ->
    receive
	{file, File} ->
	    loop(results(stop(switch(S, File)), []));
	{world, W} when W =:= map_get(world, S) ->
	    loop(S);
	{world, W} ->
	    loop(results(stop(S#{world := W}), []));
	toggle ->
	    loop(show(S, not maps:get(shown, S)));
	{csp_solve_done, W, Results} when W =:= map_get(worker, S) ->
	    pui(S, busy, [false]),
	    loop(results(S#{worker := none}, Results));
	{csp_solve_line, W, Results} when W =:= map_get(worker, S) ->
	    loop(results(S, Results));
	{csp_solve_progress, W, N, P} when W =:= map_get(worker, S) ->
	    pui(S, busy, [progress(N, P)]),
	    loop(S);
	Msg ->
	    case M:event(Pane, Msg) of
		close -> loop(show(S, false));
		clear -> loop(clear(S));
		cancel -> loop(cancel(S));
		{prove, Text, K, T} ->
		    loop(prove(remember(S, {Text, K, T}), Text, K, T));
		{pick, I} -> loop(pick(S, I));
		none -> loop(S)
	    end
    end.

%% Shown and hidden; hidden, the panel lets go of the trace it shows. The
%% panel lights the bar's button.
show(S = #{panel := Panel}, On) ->
    pui(S, show, [On]),
    Panel ! {candid_pane, "solver", On},
    On orelse (Panel ! {csp_solve, closed}),
    S1 = case On of true -> S; false -> remember(S, pui(S, query, [])) end,
    S1#{shown := On}.

%% Back to an empty pane: no lines, no answers, a run stopped, the trace
%% shown let go -- what closing and opening it again did.
clear(S = #{panel := Panel}) ->
    S1 = results(stop(S), []),
    {_, K, T} = pui(S1, query, []),
    pui(S1, query, [{"", K, T}]),
    Panel ! {csp_solve, closed},
    remember(S1, {"", K, T}).

%% Another program: the lines, the bound and the time are its own. What
%% is in the pane is kept for the file it was about, and the file picked
%% gets back what it had. The same file again -- the panel rebuilt from a
%% save -- is left alone.
switch(S = #{file := File}, File) -> S;
switch(S = #{file := Was}, File) ->
    S1 = case Was of
	     none -> S;
	     _ -> remember(S, pui(S, query, []))
	 end,
    case lists:keyfind(key(File), 1, maps:get(queries, S1)) of
	{_, Text, K, T} -> pui(S1, query, [{Text, K, T}]);
	false -> {_, K, T} = pui(S1, query, []),
		 pui(S1, query, [{"", K, T}])
    end,
    S1#{file := File}.

%% The query -- the lines, k and the time -- kept for the file in the
%% pane, this run and the next (candid's settings.config, written by the
%% panel: its process has the views). No lines, the file is forgotten.
remember(S = #{file := none}, _Q) -> S;
remember(S = #{file := File, panel := Panel, queries := Qs}, Q) ->
    case queries(File, Q, Qs) of
	Qs -> S;
	Qs1 -> Panel ! {csp_solve, pref, solver, Qs1},
	       S#{queries := Qs1}
    end.

queries() ->
    case candid:pref(solver) of
	Qs when is_list(Qs) -> [Q || Q = {F, Text, K, T} <- Qs, is_list(F),
				     is_list(Text), is_integer(K), is_integer(T)];
	_ -> []
    end.

%% The cache after File's query is {Text, K, T}: the file first, ?QUERIES
%% at most -- the oldest go, so the settings file does not grow -- and no
%% entry for a file with no lines.
queries(File, {Text, K, T}, Qs) ->
    Key = key(File),
    Rest = lists:keydelete(Key, 1, Qs),
    case string:trim(Text) of
	"" -> Rest;
	_ -> lists:sublist([{Key, Text, K, T} | Rest], ?QUERIES)
    end.

key(File) -> filename:absname(File).

%% The run stopped, what it has answered kept: the lines are still there to
%% prove again.
cancel(S = #{worker := none}) -> S;
cancel(S) ->
    S1 = stop(S),
    pui(S1, busy, ["cancelled"]),
    S1.

%% A time for the menu: 60 is "1 min", 3600 "1 h".
time_label(T) when T rem 3600 =:= 0 -> integer_to_list(T div 3600) ++ " h";
time_label(T) when T rem 60 =:= 0 -> integer_to_list(T div 60) ++ " min";
time_label(T) -> integer_to_list(T) ++ " s".

%% How far varp is with line N, from its log (candyspeak_varp:bmc/4).
progress(N, P) ->
    lists:flatten(
      [io_lib:format("line ~w", [N]),
       [io_lib:format("  k=~w", [K]) || K <- [maps:get(k, P, none)], K =/= none],
       case P of
	   #{vars := V, bound := B} -> io_lib:format("  vars ~w/~w", [B, V]);
	   _ -> ""
       end,
       [io_lib:format("  clauses ~w", [C]) || C <- [maps:get(clauses, P, none)], C =/= none]]).

prove(S = #{file := none}, _Text, _K, _T) ->
    results(S, [{0, "", "", "bad", "no program to prove", none}]);
prove(S0, Text, K, T) ->
    S = stop(S0),
    Self = self(),
    File = maps:get(file, S),
    W = spawn_link(fun() ->
			   Me = self(),
			   Rs = run(File, parse(Text), {K, T},
				    fun(Rs) -> Self ! {csp_solve_line, Me, Rs} end,
				    fun(N, P) -> Self ! {csp_solve_progress, Me, N, P} end,
				    maps:get(world, S)),
			   Self ! {csp_solve_done, Me, Rs}
		   end),
    pui(S, busy, [true]),
    results(S#{worker := W}, []).

%% A run still going is not wanted any more: told to cancel, it ends varp
%% and itself (candyspeak_varp:bmc/4); a translation going on finishes
%% first, and nothing it says is heard.
stop(S = #{worker := none}) -> S;
stop(S = #{worker := W}) ->
    unlink(W),
    W ! cancel,
    pui(S, busy, [false]),
    S#{worker := none}.

results(S, Rs0) ->
    Rs = [{I, Kind, Text, Cls, lists:flatten(Answer), T}
	  || {I, Kind, Text, Cls, Answer, T} <- Rs0],
    pui(S, results, [[{I, Kind, Text, Cls, Answer, T =/= none}
		      || {I, Kind, Text, Cls, Answer, T} <- Rs]]),
    S#{results := Rs}.

pick(S = #{panel := Panel, results := Rs}, I) ->
    case lists:keyfind(I, 1, Rs) of
	{I, _Kind, Text, _Cls, Answer, T} when T =/= none ->
	    Panel ! {csp_solve, trace, Answer ++ ": " ++ Text, T};
	_ -> ok
    end,
    S.

%%% ------------------------------------------------------------ the lines

%% [{LineNo, Kind, Text}], or {LineNo, error, Why} for a line not understood.
parse(Text) ->
    Ls = string:split(Text, "\n", all),
    [L || {N, Line} <- lists:zip(lists:seq(1, length(Ls)), Ls),
	  L <- line(N, uncomment(Line))].

uncomment(Line) ->
    string:trim(hd(string:split(Line, "//"))).

line(_N, "") -> [];
line(N, Line) ->
    {Kind, Rest} = case string:split(Line, " ") of
		       [K, R] -> {K, string:trim(R)};
		       [K] -> {K, ""}
		   end,
    case {lists:member(Kind, ["assume", "invariant", "reach", "faults"]), Rest} of
	{true, ""} -> [{N, error, Kind ++ " what?"}];
	{true, _} -> [{N, Kind, Rest}];
	{false, _} -> [{N, error, "not assume, invariant, reach or faults: " ++ Kind}]
    end.

%% Each line's answer, in order: {LineNo, Kind, Text, Cls, Answer, Trace},
%% Cls ok | bad | "" and Trace none or {At, Rows, Model}. K is the bound,
%% or {K, Timeout}: seconds for each run of varp.
run(File, Lines, K) -> run(File, Lines, K, fun(_) -> ok end, fun(_, _) -> ok end).

%% Said(Results) after each line, Prog(LineNo, Progress) while varp works.
run(File, Lines, K, Said, Prog) when is_integer(K) ->
    run(File, Lines, {K, ?TIMEOUT}, Said, Prog);
run(File, Lines, KT, Said, Prog) ->
    run(File, Lines, KT, Said, Prog, none).

%% World: the simulation every model is made with, or none. An answer made in
%% it says so -- it holds there, not in every world.
run(File, Lines, KT, Said, Prog, World) ->
    In = fun(A, Ki) when World =/= none, Ki =/= "assume", Ki =/= "faults",
			 Ki =/= error ->
		 A ++ " -- in " ++ filename:basename(World);
	    (A, _) -> A
	 end,
    {Rs, _} = lists:foldl(
		fun(L, {Acc, As}) ->
			Tell = fun(P) -> Prog(element(1, L), P) end,
			Tell(#{}),
			{{N, Ki, T, C, A, Tr}, As1} = one(File, L, KT, As, Tell),
			R = {N, Ki, T, C, In(lists:flatten(A), Ki), Tr},
			Acc1 = Acc ++ [R],
			Said(Acc1),
			{Acc1, As1}
		end, {[], [{world, W} || W <- [World], W =/= none]}, Lines),
    Rs.

one(_File, {N, error, Why}, _K, As, _Tell) ->
    {{N, "", "", "bad", Why, none}, As};
%% The fault budget for the lines after it: `#annotate varp faults max=K'
%% asked from here.
one(_File, {N, "faults", T}, _K, As, _Tell) ->
    case string:to_integer(T) of
	{F, ""} when F >= 0 ->
	    {{N, "faults", T, "", io_lib:format("at most ~w from here on", [F]),
	      none}, As ++ [{faults, F}]};
	_ -> {{N, "faults", T, "bad", "faults K: a number", none}, As}
    end;
%% Taken as it is, and checked to translate.
one(File, {N, "assume", T}, _K, As, _Tell) ->
    case model(File, "1 == 1", As ++ [T]) of
	{ok, _} -> {{N, "assume", T, "", "assumed", none}, As ++ [T]};
	E -> {{N, "assume", T, "bad", why(E), none}, As}
    end;
%% Every cycle: !(T) is never reached. Proved, it holds for what follows.
one(File, {N, "invariant", T}, KT = {K, _}, As, Tell) ->
    case solve(File, "!(" ++ T ++ ")", KT, As, Tell) of
	{proved, I} ->
	    {{N, "invariant", T, "ok",
	      io_lib:format("holds (~w-induction)", [I]), none}, As ++ [T]};
	{found, At, Rows, M} ->
	    {{N, "invariant", T, "bad",
	      io_lib:format("broken in cycle ~w", [At]), {At, Rows, M}}, As};
	{none, _} ->
	    {{N, "invariant", T, "",
	      io_lib:format("not broken within ~w cycles, not proved", [K]),
	      none}, As};
	E -> {{N, "invariant", T, "bad", why(E), none}, As}
    end;
one(File, {N, "reach", T}, KT = {K, _}, As, Tell) ->
    R = case solve(File, T, KT, As, Tell) of
	    {found, At, Rows, M} ->
		{"ok", io_lib:format("reached in cycle ~w", [At]), {At, Rows, M}};
	    {proved, I} ->
		{"bad", io_lib:format("never (~w-induction)", [I]), none};
	    {none, _} ->
		{"", io_lib:format("not within ~w cycles, not proved never", [K]),
		 none};
	    E -> {"bad", why(E), none}
	end,
    {Cls, Answer, Tr} = R,
    {{N, "reach", T, Cls, lists:flatten(Answer), Tr}, As}.

model(File, Goal, As) ->
    Fs = [{fault_max, F} || {faults, F} <- As],
    try candyspeak_varp:model(File, [{sim, W} || {world, W} <- As] ++
				  [{reach, Goal}, {params, fixed},
				     {cycle_assumes, [A || A <- As, is_list(A)]}] ++
				  lists:sublist(lists:reverse(Fs), 1))
    catch throw:Why -> {error, Why}
    end.

solve(File, Goal, {K, Timeout}, As, Tell) ->
    case {model(File, Goal, As), candyspeak_varp:varp_cmd()} of
	{_, none} -> {error, varp};
	{{ok, M = #{name := Name}}, Sh} ->
	    case candyspeak_varp:prove(M, "--property " ++ Name ++ "_reach",
				       K, Timeout, Sh, Tell) of
		{found, At, Rows} -> {found, At, Rows, M};
		Other -> Other
	    end;
	{E, _} -> E
    end.

why({error, varp}) ->
    "varp not found: put varp on the code path, or set VARP_SH";
why({no_transitions, []}) ->
    "the model has NO transitions: every goal would come back unreachable, "
	"and any proof would say nothing -- see the log";
why({no_transitions, Blame}) ->
    "an annotation has painted the model into a corner, no run gets out "
	"of the first step -- check " ++ string:join(Blame, "; ");
why({error, {instances_not_modelled, Ms}}) ->
    "no #module for " ++ string:join(Ms, ", ");
why({error, {varp_annotate, _Loc, _Kind, {not_modelled, _T, Names}}}) ->
    "the model has nothing for " ++ string:join(Names, ", ");
why({error, {varp_annotate, _Loc, _Kind, {syntax, S}}}) ->
    "syntax: " ++ S;
why({error, {varp_annotate, _Loc, _Kind, Why}}) ->
    lists:flatten(io_lib:format("~p", [Why]));
why({error, Out}) when is_list(Out) ->
    "varp: " ++ hd(string:split(Out, "\n") ++ [""]);
why(Error) ->
    lists:flatten(io_lib:format("~p", [Error])).
