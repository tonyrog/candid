%%% The solver's pane for the browser, through wse: in the panel's dock
%%% (candid_wse). csp_solve proves, this shows it.

-module(csp_solve_wse).

-export([pane/6, show/3, results/3, busy/3, query/2, query/3, event/2]).

%% Hidden until show/3. Its events go to the process that makes it.
pane(Ws, Title, Ks, K0, Ts, T0) ->
    {Box, Close} = candid_wse:dock_pane(Ws, Title, right),
    Text = el(Ws, Box, "textarea", "flex:1;resize:none;font:13px monospace;"
	      "background:#111;color:#eee;border:none;padding:6px 8px"),
    wse:set(Ws, Text, "title", "a line: assume | invariant | reach, then a "
	    "condition on one cycle -- X what it reads, X' what it leaves, "
	    "A => B; // a comment"),
    wse:set(Ws, Text, "id", "csp_solve_text"),
    Foot = el(Ws, Box, "div", "display:flex;gap:6px;padding:4px 8px;"
	      "border-top:1px solid #333;align-items:center"),
    {ok, Ev} = wse:create_event(Ws),
    %% prove says the lines, k and the time with it: one message, nothing
    %% in between
    B = el(Ws, Foot, "button", lists:flatten(candid_wse:btn_style(false))),
    wse:appendChild(Ws, B, wse:createTextNode(Ws, "prove")),
    Ksel = select(Ws, Foot, "csp_solve_k", Ks, K0,
		  fun(K) -> "k \x{2264} " ++ integer_to_list(K) end),
    Tsel = select(Ws, Foot, "csp_solve_t", Ts, T0, fun csp_solve:time_label/1),
    wse:set(Ws, Tsel, "title", "how long varp may take on each run: a line "
	    "is a search, and then a proof"),
    wse:set(Ws, B, "onclick",
	    wse:newf(Ws, "", "{ Wse.notify(" ++ integer_to_list(Ev) ++
		     ", 'prove=' + document.getElementById('csp_solve_k').value"
		     " + ',' + document.getElementById('csp_solve_t').value"
		     " + ';' + document.getElementById('csp_solve_text').value); }")),
    Cl = el(Ws, Foot, "button", lists:flatten(candid_wse:btn_style(false))),
    wse:appendChild(Ws, Cl, wse:createTextNode(Ws, "clear")),
    wse:set(Ws, Cl, "title", "the lines and the answers gone, a trace let go"),
    wse:set(Ws, Cl, "onclick",
	    wse:newf(Ws, "", "{ Wse.notify(" ++ integer_to_list(Ev) ++
		     ", 'clear='); }")),
    Ca = el(Ws, Foot, "button", lists:flatten(candid_wse:btn_style(false))),
    wse:appendChild(Ws, Ca, wse:createTextNode(Ws, "cancel")),
    wse:set(Ws, Ca, "title", "stop the run; the lines and the answers so far stay"),
    wse:set(Ws, Ca, "onclick",
	    wse:newf(Ws, "", "{ Wse.notify(" ++ integer_to_list(Ev) ++
		     ", 'cancel='); }")),
    Busy = el(Ws, Foot, "span", "color:#fb3;min-width:2em"),
    Res = el(Ws, Box, "div", "flex:1;overflow:auto;padding:4px 8px;"
	     "white-space:pre;font-size:12px;border-top:1px solid #333"),
    #{box => Box, ev => Ev, close => Close, busy => Busy, res => Res,
      text => Text, k => K0, t => T0, k_sel => Ksel, t_sel => Tsel}.

%% A choice of the values Vs, V0 picked, each labelled by Label.
select(Ws, Foot, Id, Vs, V0, Label) ->
    Sel = el(Ws, Foot, "select", "font:13px monospace;background:#333;"
	     "color:#ccc;border:1px solid #555"),
    wse:set(Ws, Sel, "id", Id),
    [begin
	 O = wse:createElement(Ws, "option"),
	 wse:set(Ws, O, "value", integer_to_list(V)),
	 V =:= V0 andalso wse:set(Ws, O, "selected", true),
	 wse:appendChild(Ws, O, wse:createTextNode(Ws, candid_wse:u(Label(V)))),
	 wse:appendChild(Ws, Sel, O)
     end || V <- Vs],
    Sel.

show(Ws, #{box := Box}, On) ->
    candid_wse:dock_show(Ws, Box, On).

%% What the person did.
event(#{ev := Id}, {notify, Id, _, "prove=" ++ Data}) ->
    [KT, Text] = string:split(Data, ";"),
    [K, T] = string:split(KT, ","),
    {prove, Text, list_to_integer(K), list_to_integer(T)};
event(#{ev := Id}, {notify, Id, _, "pick=" ++ I}) -> {pick, list_to_integer(I)};
event(#{ev := Id}, {notify, Id, _, "clear=" ++ _}) -> clear;
event(#{ev := Id}, {notify, Id, _, "cancel=" ++ _}) -> cancel;
event(#{close := Id}, {notify, Id, _, _})         -> close;
event(_P, _Msg)                                   -> none.

%% A row a line: its number, its kind and condition, the answer. One with a
%% trace shows it on a click.
results(Ws, #{res := Res, ev := Ev}, Rows) ->
    wse:set(Ws, Res, "textContent", ""),
    [begin
	 A = el(Ws, Res, "div", "color:#aaa;margin-top:4px"),
	 wse:appendChild(Ws, A, wse:createTextNode(
				  Ws, candid_wse:u(io_lib:format("~3w  ~-9s ~s",
								 [I, Kind, Text])))),
	 B = el(Ws, Res, "div", "color:" ++ colour(Cls) ++ ";padding-left:5em" ++
		    case Tr of true -> ";cursor:pointer"; false -> "" end),
	 wse:appendChild(Ws, B, wse:createTextNode(
				  Ws, candid_wse:u(Answer ++
						       case Tr of
							   true -> "   \x{25B8} show";
							   false -> ""
						       end))),
	 Tr andalso wse:set(Ws, B, "onclick",
			    wse:newf(Ws, "", "{ Wse.notify(" ++ integer_to_list(Ev) ++
				     ", 'pick=" ++ integer_to_list(I) ++ "'); }"))
     end || {I, Kind, Text, Cls, Answer, Tr} <- Rows],
    ok.

%% The query as it is -- the lines, k and the time -- and one put in its
%% place; the answers go by results/3.
query(Ws, #{text := Text, k := K0, t := T0, k_sel := Ksel, t_sel := Tsel}) ->
    {value(Ws, Text), int(value(Ws, Ksel), K0), int(value(Ws, Tsel), T0)}.

query(Ws, #{text := Text, k_sel := Ksel, t_sel := Tsel}, {S, K, T}) ->
    wse:set(Ws, Text, "value", candid_wse:u(S)),
    wse:set(Ws, Ksel, "value", integer_to_list(K)),
    wse:set(Ws, Tsel, "value", integer_to_list(T)),
    ok.

value(Ws, E) ->
    case wse:get(Ws, E, "value") of
	{ok, S} when is_list(S) -> S;
	{ok, S} when is_binary(S) -> unicode:characters_to_list(S);
	_ -> ""
    end.

int(S, Default) ->
    case string:to_integer(S) of
	{I, ""} -> I;
	_ -> Default
    end.

%% On: true, false, or how far a run is (csp_solve:progress/2).
busy(Ws, #{busy := B}, On) ->
    wse:set(Ws, B, "textContent", case On of
				      true -> "...";
				      false -> "";
				      T -> candid_wse:u(T)
				  end).

colour("ok")  -> "#7d7";
colour("bad") -> "#f77";
colour(_)     -> "#db6".

el(Ws, Parent, Tag, Style) ->
    E = wse:createElement(Ws, Tag),
    wse:setStyle(Ws, E, Style),
    wse:appendChild(Ws, Parent, E),
    E.
