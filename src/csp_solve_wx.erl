%%% The solver's pane for the desktop: in the panel's dock (candid_wx), made
%%% by the solver's process, so its events go there and a rebuild of the
%%% panel leaves it standing. csp_solve proves, this shows it.

-module(csp_solve_wx).

-include_lib("wx/include/wx.hrl").

-export([pane/6, show/3, results/3, busy/3, query/2, query/3, event/2]).

%% Hidden until show/3: the lines, prove within k and a time a run, and an
%% answer a line.
pane(H = #{env := Env}, Title, Ks, K0, Ts, T0) ->
    wx:set_env(Env),
    {P, S} = candid_wx:dock_pane(H, Title, right, {csp_solve_wx, close}),
    Pid = self(),
    {TextR, Text} = candid_wx:focus_ring(
		      H, P, fun(R) ->
				    wxTextCtrl:new(R, ?wxID_ANY,
						   [{style, ?wxTE_MULTILINE bor ?wxTE_RICH2}])
			    end),
    wxWindow:setFont(Text, candid_wx:font(H)),
    candid_wx:bg(H, Text, {17, 17, 17}),
    candid_wx:fg(H, Text, {238, 238, 238}),
    wxWindow:setToolTip(Text, "a line: assume | invariant | reach, then a "
			"condition on one cycle -- X what it reads, X' what it "
			"leaves, A => B; // a comment"),
    wxSizer:add(S, TextR, [{proportion, 1}, {flag, ?wxEXPAND}]),
    Foot = wxBoxSizer:new(?wxHORIZONTAL),
    put(csp_solve_k, K0),
    put(csp_solve_t, T0),
    Sel = candid_wx:menu_btn(H, P, ["k \x{2264} " ++ integer_to_list(X) || X <- Ks],
			     length(lists:takewhile(fun(X) -> X =/= K0 end, Ks)),
			     fun(I) -> Pid ! {csp_solve_wx, k, lists:nth(I, Ks)} end),
    Tsel = candid_wx:menu_btn(H, P, [csp_solve:time_label(X) || X <- Ts],
			      length(lists:takewhile(fun(X) -> X =/= T0 end, Ts)),
			      fun(I) -> Pid ! {csp_solve_wx, t, lists:nth(I, Ts)} end),
    wxWindow:setToolTip(Tsel, "how long varp may take on each run: a line is "
			"a search, and then a proof"),
    Prove = candid_wx:btn(H, P, "prove",
			  #{click => fun() ->
					     Pid ! {csp_solve_wx, prove,
						    wxTextCtrl:getValue(Text)}
				     end}),
    Clear = candid_wx:btn(H, P, "clear",
			  #{click => fun() -> Pid ! {csp_solve_wx, clear} end}),
    wxWindow:setToolTip(Clear, "the lines and the answers gone, a trace let go"),
    Cancel = candid_wx:btn(H, P, "cancel",
			   #{click => fun() -> Pid ! {csp_solve_wx, cancel} end}),
    wxWindow:setToolTip(Cancel, "stop the run; the lines and the answers so far stay"),
    Busy = wxStaticText:new(P, ?wxID_ANY, "  "),
    candid_wx:fg(H, Busy, {255, 187, 51}),
    [wxSizer:add(Foot, W, [{flag, ?wxRIGHT bor ?wxALIGN_CENTER_VERTICAL},
			   {border, 4}]) || W <- [Prove, Sel, Tsel, Cancel, Clear]],
    wxSizer:add(Foot, Busy, [{proportion, 1},
			     {flag, ?wxRIGHT bor ?wxALIGN_CENTER_VERTICAL}, {border, 4}]),
    wxSizer:add(S, Foot, [{flag, ?wxEXPAND bor ?wxTOP bor ?wxBOTTOM}, {border, 2}]),
    Res = wxScrolledWindow:new(P),
    wxScrolledWindow:setScrollRate(Res, 0, 10),
    wxWindow:setSizer(Res, wxBoxSizer:new(?wxVERTICAL)),
    candid_wx:bg(H, Res, {27, 27, 27}),
    wxSizer:add(S, Res, [{proportion, 1}, {flag, ?wxEXPAND}]),
    #{h => H, pane => P, text => Text, res => Res, busy => Busy, k => K0,
      t => T0, ks => Ks, ts => Ts, k_btn => Sel, t_btn => Tsel}.

show(H, #{pane := P}, On) ->
    candid_wx:dock_show(H, P, On).

%% What the person did. k and the time are kept here: prove says them
%% with the lines.
event(#{k := _}, {csp_solve_wx, k, K})  -> put(csp_solve_k, K), none;
event(#{k := _}, {csp_solve_wx, t, T})  -> put(csp_solve_t, T), none;
event(#{k := K0}, {csp_solve_wx, prove, Text}) ->
    {prove, Text, case get(csp_solve_k) of undefined -> K0; K -> K end,
     get(csp_solve_t)};
event(_P, {csp_solve_wx, pick, I})      -> {pick, I};
event(_P, {csp_solve_wx, close})        -> close;
event(_P, {csp_solve_wx, clear})        -> clear;
event(_P, {csp_solve_wx, cancel})       -> cancel;
event(_P, _Msg)                         -> none.

%% A row a line: its number, its kind and condition, the answer. One with a
%% trace is underlined and shows it on a click.
results(H, #{res := Res}, Rows) ->
    %% The rows' colours go before the rows: the theme sets the colour of
    %% every window it knows, and one that is gone is a segfault.
    candid_wx:forget(H, solve_rows),
    wxWindow:destroyChildren(Res),
    candid_wx:in_scope(H, solve_rows, fun() -> rows(H, Res, Rows) end),
    wxScrolledWindow:fitInside(Res),
    wxWindow:layout(Res),
    ok.

rows(H, Res, Rows) ->
    S = wxWindow:getSizer(Res),
    Pid = self(),
    [begin
	 L = lists:flatten(io_lib:format("~3w  ~-9s ~s", [I, Kind, Text])),
	 A = wxStaticText:new(Res, ?wxID_ANY, L),
	 wxWindow:setFont(A, candid_wx:font(H)),
	 candid_wx:fg(H, A, {170, 170, 170}),
	 B = wxStaticText:new(Res, ?wxID_ANY, "       " ++ Answer ++
				  case Tr of true -> "   \x{25B8} show"; false -> "" end),
	 wxWindow:setFont(B, candid_wx:font(H)),
	 candid_wx:fg(H, B, colour(Cls)),
	 Tr andalso
	     wxWindow:connect(B, left_down,
			      [{callback, fun(_, _) ->
						  Pid ! {csp_solve_wx, pick, I}
					  end}]),
	 Tr andalso wxWindow:setToolTip(B, "show the trace in the code view"),
	 wxSizer:add(S, A, [{flag, ?wxLEFT bor ?wxTOP}, {border, 4}]),
	 wxSizer:add(S, B, [{flag, ?wxLEFT}, {border, 4}])
     end || {I, Kind, Text, Cls, Answer, Tr} <- Rows],
    ok.

%% The query as it is -- the lines, k and the time -- and one put in its
%% place; the answers go by results/3.
query(_H, #{text := Text, k := K0, t := T0}) ->
    {wxTextCtrl:getValue(Text),
     case get(csp_solve_k) of undefined -> K0; K -> K end,
     case get(csp_solve_t) of undefined -> T0; T -> T end}.

query(H, #{text := Text, ks := Ks, ts := Ts, k_btn := KB, t_btn := TB},
      {S, K, T}) ->
    wxTextCtrl:setValue(Text, S),
    put(csp_solve_k, K),
    put(csp_solve_t, T),
    lists:member(K, Ks) andalso
	candid_wx:menu_set(H, KB, "k \x{2264} " ++ integer_to_list(K)),
    lists:member(T, Ts) andalso
	candid_wx:menu_set(H, TB, csp_solve:time_label(T)),
    ok.

%% On: true, false, or how far a run is (csp_solve:progress/2).
busy(_H, #{busy := B}, On) ->
    candid_wx:label(B, busy_text(On)).

busy_text(true) -> "...";
busy_text(false) -> "  ";
busy_text(T) -> T.

colour("ok")  -> {119, 221, 119};
colour("bad") -> {255, 119, 119};
colour(_)     -> {221, 187, 102}.
