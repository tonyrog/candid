%%% The chat's pane for the desktop: the right of the panel's dock
%%% (candid_wx), made by the chat's process, so its events go there and a
%%% rebuild of the panel leaves it standing. csp_chat converses, this shows it.

-module(csp_chat_wx).

-include_lib("wx/include/wx.hrl").

-export([pane/2, show/3, say/4, clear/2, busy/3, event/2]).

%% Hidden until show/3. Enter sends, shift+Enter is a new line.
pane(H = #{env := Env}, Title) ->
    wx:set_env(Env),
    {P, S} = candid_wx:dock_pane(H, Title, right, {csp_chat_wx, close}),
    {LogR, Log} = candid_wx:focus_ring(
		    H, P, fun(R) ->
				  wxTextCtrl:new(R, ?wxID_ANY,
						 [{style, ?wxTE_MULTILINE bor ?wxTE_READONLY
						   bor ?wxTE_RICH2 bor ?wxTE_WORDWRAP}])
			  end),
    wxWindow:setFont(Log, candid_wx:font(H)),
    candid_wx:bg(H, Log, {27, 27, 27}),
    wxSizer:add(S, LogR, [{proportion, 1}, {flag, ?wxEXPAND}]),
    Foot = wxBoxSizer:new(?wxHORIZONTAL),
    {InR, In} = candid_wx:focus_ring(
		  H, P, fun(R) ->
				wxTextCtrl:new(R, ?wxID_ANY, [{style, ?wxTE_MULTILINE},
							      {size, {-1, 60}}])
			end),
    wxWindow:setFont(In, candid_wx:font(H)),
    candid_wx:bg(H, In, {17, 17, 17}),
    candid_wx:fg(H, In, {238, 238, 238}),
    wxWindow:setToolTip(In, "Enter sends, shift+Enter is a new line"),
    Pid = self(),
    wxWindow:connect(In, key_down,
		     [{callback,
		       fun(#wx{event = #wxKey{keyCode = ?WXK_RETURN,
					      shiftDown = false}}, _O) ->
			       Pid ! {csp_chat_wx, send, wxTextCtrl:getValue(In)},
			       wxTextCtrl:clear(In);
			  (_E, O) -> wxEvent:skip(O)
		       end}]),
    wxSizer:add(Foot, InR, [{proportion, 1}, {flag, ?wxEXPAND}]),
    Busy = wxStaticText:new(P, ?wxID_ANY, "  ", [{size, {30, -1}}]),
    candid_wx:fg(H, Busy, {255, 187, 51}),
    wxSizer:add(Foot, Busy, [{flag, ?wxLEFT bor ?wxALIGN_CENTER_VERTICAL}, {border, 6}]),
    wxSizer:add(S, Foot, [{flag, ?wxEXPAND bor ?wxTOP}, {border, 2}]),
    candid_wx:rich(H, Log, fun colour/2),
    #{pane => P, log => Log, input => In, busy => Busy}.

show(H, #{pane := P}, On) ->
    candid_wx:dock_show(H, P, On).

%% What the person did: a line to send, or the pane closed.
event(_P, {csp_chat_wx, send, Text}) -> {send, Text};
event(_P, {csp_chat_wx, close})      -> close;
event(_P, _Msg)                      -> none.

say(H, #{log := Log}, Who, Text) ->
    Prefix = case Who of user -> "\n> "; note -> "  \x{b7} "; _ -> "" end,
    candid_wx:rich_add(H, Log, Who,
		       Prefix ++ unicode:characters_to_list(Text) ++ "\n").

%% On the dark ground, and on the light one: the dark ones turned over would
%% come out too pale to read on white.
colour(false, user)      -> {153, 204, 255};
colour(false, assistant) -> {238, 238, 238};
colour(false, note)      -> {136, 136, 136};
colour(false, error)     -> {255, 102, 102};
colour(false, console)   -> {136, 221, 136};
colour(true, user)       -> {10, 70, 160};
colour(true, assistant)  -> {20, 20, 20};
colour(true, note)       -> {90, 90, 90};
colour(true, error)      -> {190, 30, 30};
colour(true, console)    -> {20, 100, 30}.

%% Another panel's dialog comes: what was said goes.
clear(_H, #{log := Log}) ->
    wxTextCtrl:clear(Log).

busy(_H, #{busy := B}, On) ->
    candid_wx:label(B, case On of true -> "..."; false -> "  " end).
