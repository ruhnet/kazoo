%%%-----------------------------------------------------------------------------
%%% @copyright (C) 2026-2026, 2600Hz
%%% @doc When a ringing leg is rejected, cancel the legs which are still ringing
%%% for the same member of a ring group, leaving the other members alone.
%%%
%%% FreeSWITCH's `fail_on_single_reject' applies to a whole bridge, so callflow
%%% instead tags each leg with the channel vars `Reject-Scope-ID' and
%%% `Reject-Scope-Causes' (see `reject_scope' in `cf_ring_group').
%%%
%%% This needs `CHANNEL_HANGUP' to be in the `fs_additional_events' setting.
%%% `CHANNEL_DESTROY' is no substitute: FreeSWITCH holds it for every leg until
%%% the bridge as a whole has been answered or has failed.
%%%
%%% If anything here fails, the remaining legs just keep ringing.
%%%
%%% @author Ruel Tmeizeh (www.ruhnet.co) - for WeUC Ltd.
%%% @end
%%%-----------------------------------------------------------------------------
-module(ecallmgr_fs_reject_scope).

-export([handle_hangup/3]).

-include("ecallmgr.hrl").

%% Makes FreeSWITCH tell the phone the call was completed elsewhere, so it is
%% not shown as missed.
-define(CANCEL_CAUSE, <<"LOSE_RACE">>).

%%------------------------------------------------------------------------------
%% @doc Called for each hangup on the node, so we return as quickly as possible
%% unless the leg was rejected within a scope.
%% @end
%%------------------------------------------------------------------------------
-spec handle_hangup(atom(), kz_term:api_binary(), kzd_freeswitch:data()) -> 'ok'.
handle_hangup(Node, UUID, Props) ->
    case rejected_scope(Props) of
        'undefined' -> 'ok';
        {ScopeId, OriginatorId} -> cancel_scope(Node, UUID, ScopeId, OriginatorId)
    end.

-spec rejected_scope(kzd_freeswitch:data()) -> {kz_term:ne_binary(), kz_term:ne_binary()} | 'undefined'.
rejected_scope(Props) ->
    ScopeId = props:get_ne_binary_value(?GET_CCV(<<"Reject-Scope-ID">>), Props),
    OriginatorId = kzd_freeswitch:other_leg_call_id(Props),
    case ScopeId =/= 'undefined'
        andalso OriginatorId =/= 'undefined'
        andalso is_reject_cause(Props)
        %% the far end of a forwarded call, often a carrier, does not speak for
        %% the member's other devices, so we want to exclude them:
        andalso not kzd_freeswitch:is_loopback(Props)
        andalso is_handling_locally(Props)
    of
        'true' -> {ScopeId, OriginatorId};
        'false' -> 'undefined'
    end.

-spec is_reject_cause(kzd_freeswitch:data()) -> boolean().
is_reject_cause(Props) ->
    Causes = props:get_binary_value(?GET_CCV(<<"Reject-Scope-Causes">>), Props, <<>>),
    lists:member(props:get_value(<<"Hangup-Cause">>, Props)
                ,[kz_binary:strip(Cause) || Cause <- binary:split(Causes, <<",">>, ['global'])]
                ).

%% every ecallmgr connected to the media server gets the event
-spec is_handling_locally(kzd_freeswitch:data()) -> boolean().
is_handling_locally(Props) ->
    case props:get_value(?GET_CCV(<<"Ecallmgr-Node">>), Props) of
        'undefined' -> 'true';
        EcallmgrNode -> EcallmgrNode =:= kz_term:to_binary(node())
    end.

%%------------------------------------------------------------------------------
%% @doc The legs are read from the originating channel instead of our channels
%% table because a leg with a delayed start (ring group) is not in there until
%% after it starts ringing.
%% @end
%%------------------------------------------------------------------------------
-spec cancel_scope(atom(), kz_term:ne_binary(), kz_term:ne_binary(), kz_term:ne_binary()) -> 'ok'.
cancel_scope(Node, RejectedId, ScopeId, OriginatorId) ->
    kz_util:put_callid(OriginatorId),
    LegIds = lists:delete(RejectedId, leg_ids(ecallmgr_util:getvar(Node, OriginatorId, <<"originated_legs">>))),
    lager:info("leg ~s was rejected, canceling other legs in same scope ~s", [RejectedId, ScopeId]),
    lists:foreach(fun(LegId) -> maybe_cancel_leg(Node, LegId, ScopeId) end, LegIds).

%% each leg is `{UUID};{CALLEE_NAME};{CALLEE_NUMBER}'
-spec leg_ids(kz_term:api_binary()) -> kz_term:ne_binaries().
leg_ids(OriginatedLegs) ->
    [hd(binary:split(Leg, <<";">>)) || Leg <- ecallmgr_util:unserialize_fs_array(OriginatedLegs)].

-spec maybe_cancel_leg(atom(), kz_term:ne_binary(), kz_term:ne_binary()) -> 'ok'.
maybe_cancel_leg(Node, LegId, ScopeId) ->
    case ecallmgr_util:getvar(Node, LegId, ?CCV(<<"Reject-Scope-ID">>)) =:= ScopeId
        %% ask FreeSWITCH, our channels table may lag behind
        andalso ecallmgr_util:getvar(Node, LegId, <<"endpoint_disposition">>) =/= <<"ANSWER">>
    of
        'false' -> 'ok';
        'true' ->
            lager:debug("killing scoped leg ~s with cause ~s", [LegId, ?CANCEL_CAUSE]),
            _ = freeswitch:api(Node, 'uuid_kill', <<LegId/binary, " ", ?CANCEL_CAUSE/binary>>),
            'ok'
    end.

