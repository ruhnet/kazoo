%%%-----------------------------------------------------------------------------
%%% @copyright (C) 2010-2026, 2600Hz
%%% @doc Record something
%%% "data":{
%%%   "action":["start","stop","mask","unmask"] // one of these
%%%   ,"time_limit":600 // in seconds, how long to record the call
%%%   ,"format":["mp3","wav"] // what format to store the recording in
%%%   ,"url":"http://server.com/path/to/dump/file" // what URL to PUT the file to
%%%   ,"prompt_id":"media_id" // optional, played to both parties after the action
%%% }
%%%
%%% `mask', `unmask' and `stop' act on both legs of the bridge, whichever
%%% party pressed the code, so pausing/stopping covers the account recording
%%% and either endpoint's recording.
%%%
%%% @author James Aimonetti
%%% @author Ruel Tmeizeh (for WeUC Ltd.)
%%% @end
%%%-----------------------------------------------------------------------------
-module(konami_record_call).

-export([handle/2
        ,number_builder/1
        ]).

-include("konami.hrl").

-spec handle(kz_json:object(), kapps_call:call()) -> {'continue', kapps_call:call()}.
handle(Data, Call) ->
    Call1 = handle(Data, Call, get_action(kz_json:get_ne_binary_value(<<"action">>, Data))),
    {'continue', Call1}.

-spec handle(kz_json:object(), kapps_call:call(), kz_term:ne_binary()) -> kapps_call:call().
handle(Data, Call, Action) ->
    Call1 = handle_action(Data, Call, Action),
    _ = maybe_play_prompt(Data, Call1, Action),
    Call1.

-spec handle_action(kz_json:object(), kapps_call:call(), kz_term:ne_binary()) -> kapps_call:call().
handle_action(Data, Call, <<"mask">>) ->
    Legs = recording_legs(Data, Call),
    lager:debug("masking recording on ~p", [Legs]),
    lists:foldl(fun kapps_call:mask_recording/2, Call, Legs);
handle_action(Data, Call, <<"unmask">>) ->
    Legs = recording_legs(Data, Call),
    lager:debug("unmasking recording on ~p", [Legs]),
    lists:foldl(fun kapps_call:unmask_recording/2, Call, Legs);
handle_action(Data, Call, <<"start">>) ->
    lager:debug("starting recording, see you on the other side"),
    Result = save_record_param(Data, Call),
    lager:debug("result saved circle_cloud param: ~p", [Result]),
    kapps_call:start_recording(Data, Call);
handle_action(Data, Call, <<"stop">>) ->
    CallId = kapps_call:call_id(Call),
    _ = kapps_call:stop_recording(Call),
    _ = [stop_leg_recording(Leg, Call)
         || Leg <- recording_legs(Data, Call),
            Leg =/= CallId
        ],
    lager:debug("sent command to stop recording call"),
    Call.

%%------------------------------------------------------------------------------
%% @doc Stop the current recording on a leg other than this call's own leg.
%% Same mechanism as `kapps_call:mask_recording/3' for other legs: the command
%% carries the leg's Call-ID and ecallmgr stops `${media_recordings[0]}' on it.
%% @end
%%------------------------------------------------------------------------------
-spec stop_leg_recording(kz_term:ne_binary(), kapps_call:call()) -> 'ok'.
stop_leg_recording(LegId, Call) ->
    lager:debug("stopping recording on other leg ~s", [LegId]),
    kapps_call_command:stop_record_call([{<<"Call-ID">>, LegId}], Call).

%%------------------------------------------------------------------------------
%% @doc Legs whose recordings should be [un]masked/stopped: both sides of the
%% bridge, regardless of which party pressed the code. Recordings can live on
%% either leg: account/callflow recordings on this call's leg and endpoint
%% recordings ("record_on_answer" etc) on the endpoint's own leg. A leg with
%% no active recording is harmless, ecallmgr just logs it and moves on.
%%
%% `a_leg'/`b_leg' are the legs konami_code_statem is tracking when the code
%% was dialed; `dtmf_leg' is the leg the DTMF came from.
%% @end
%%------------------------------------------------------------------------------
-spec recording_legs(kz_json:object(), kapps_call:call()) -> kz_term:ne_binaries().
recording_legs(Data, Call) ->
    Legs = [kapps_call:call_id(Call)
           ,kz_json:get_ne_binary_value(<<"dtmf_leg">>, Data)
           ,kz_json:get_ne_binary_value(<<"a_leg">>, Data)
           ,kz_json:get_ne_binary_value(<<"b_leg">>, Data)
           ,kapps_call:other_leg_call_id(Call)
           ],
    lists:reverse(
      lists:foldl(fun maybe_add_leg/2, [], Legs)
     ).

-spec maybe_add_leg(kz_term:api_binary(), kz_term:ne_binaries()) -> kz_term:ne_binaries().
maybe_add_leg(<<_/binary>> = Leg, Acc) when byte_size(Leg) > 0 ->
    case lists:member(Leg, Acc) of
        'true' -> Acc;
        'false' -> [Leg | Acc]
    end;
maybe_add_leg(_Leg, Acc) -> Acc.

%%------------------------------------------------------------------------------
%% @doc If `prompt_id' is set in the metaflow data, play it to both parties
%% once the action has been sent (e.g. "recording paused"/"recording resumed").
%% Played with `uuid_displace' on each leg (same legs as mask/unmask) so it
%% is injected into existing audio and doesn't conflict with hold, etc.
%% @end
%%------------------------------------------------------------------------------
-spec maybe_play_prompt(kz_json:object(), kapps_call:call(), kz_term:ne_binary()) -> 'ok'.
maybe_play_prompt(Data, Call, Action) ->
    case kz_json:get_ne_binary_value(<<"prompt_id">>, Data) of
        'undefined' -> 'ok';
        PromptId -> play_prompt(Data, Call, Action, PromptId)
    end.

-spec play_prompt(kz_json:object(), kapps_call:call(), kz_term:ne_binary(), kz_term:ne_binary()) -> 'ok'.
play_prompt(Data, Call, Action, PromptId) ->
    case kz_media_util:media_path(PromptId, kapps_call:account_id(Call)) of
        'undefined' ->
            lager:info("invalid prompt_id ~s for record_call ~s, not playing", [PromptId, Action]);
        Media ->
            Legs = recording_legs(Data, Call),
            lager:debug("playing record_call ~s prompt ~s to ~p", [Action, Media, Legs]),
            lists:foreach(fun(Leg) -> kapps_call_command:displace(Media, Leg, Call) end, Legs)
    end.

-spec get_action(kz_term:api_ne_binary()) -> kz_term:ne_binary().
get_action('undefined') -> <<"start">>;
get_action(<<"mask">>) -> <<"mask">>;
get_action(<<"unmask">>) -> <<"unmask">>;
get_action(<<"stop">>) -> <<"stop">>;
get_action(_) -> <<"start">>.

-spec number_builder(kz_json:object()) -> kz_json:object().
number_builder(DefaultJObj) ->
    io:format("Let's configure a 'record_call' metaflow~n", []),

    {'ok', [Number]} = io:fread("What number should invoke 'record_call'? ", "~d"),

    K = [<<"numbers">>, kz_term:to_binary(Number)],

    case number_builder_check(kz_json:get_value(K, DefaultJObj)) of
        'undefined' -> kz_json:delete_key(K, DefaultJObj);
        NumberJObj -> kz_json:set_value(K, NumberJObj, DefaultJObj)
    end.

-spec number_builder_check(kz_term:api_object()) -> kz_term:api_object().
number_builder_check('undefined') ->
    number_builder_action(kz_json:new());
number_builder_check(NumberJObj) ->
    io:format("  Existing config for this number: ~s~n", [kz_json:encode(NumberJObj)]),
    io:format("  e. Edit Number~n", []),
    io:format("  d. Delete Number~n", []),
    {'ok', [Option]} = io:fread("What would you like to do: ", "~s"),
    number_builder_check_option(NumberJObj, Option).

-spec number_builder_check_option(kz_json:object(), string()) -> kz_term:api_object().
number_builder_check_option(NumberJObj, "e") ->
    number_builder_action(NumberJObj);
number_builder_check_option(_NumberJObj, "d") ->
    'undefined';
number_builder_check_option(NumberJObj, _Option) ->
    io:format("invalid selection~n", []),
    number_builder_check(NumberJObj).

-spec number_builder_action(kz_json:object()) -> kz_json:object().
number_builder_action(NumberJObj) ->
    {'ok', [Action]} = io:fread("What action: 'start' or 'stop': ", "~s"),
    number_builder_time_limit(NumberJObj, kz_term:to_binary(Action)).

-spec number_builder_time_limit(kz_json:object(), kz_term:ne_binary()) -> kz_json:object().
number_builder_time_limit(NumberJObj, Action) ->
    {'ok', [TimeLimit]} = io:fread("How many seconds to limit the recording to: ", "~d"),
    number_builder_format(NumberJObj, Action, TimeLimit).

-spec number_builder_format(kz_json:object(), kz_term:ne_binary(), pos_integer()) -> kz_json:object().
number_builder_format(NumberJObj, Action, TimeLimit) ->
    {'ok', [Format]} = io:fread("What format would you like the recording? ('wav' or 'mp3'): ", "~3s"),
    number_builder_url(NumberJObj, Action, TimeLimit, kz_term:to_binary(Format)).

-spec number_builder_url(kz_json:object(), kz_term:ne_binary(), pos_integer(), kz_term:ne_binary()) -> kz_json:object().
number_builder_url(NumberJObj, Action, TimeLimit, Format) ->
    {'ok', [URL]} = io:fread("What URL to send the recording to at the end: ", "~s"),
    metaflow_jobj(NumberJObj, Action, TimeLimit, Format, kz_term:to_binary(URL)).

-spec metaflow_jobj(kz_json:object(), kz_term:ne_binary(), pos_integer(), kz_term:ne_binary(), kz_term:ne_binary()) -> kz_json:object().
metaflow_jobj(NumberJObj, Action, TimeLimit, Format, URL) ->
    kz_json:set_values([{<<"module">>, <<"record_call">>}
                       ,{<<"data">>, data(Action, TimeLimit, Format, URL)}
                       ], NumberJObj).

-spec data(kz_term:ne_binary(), pos_integer(), kz_term:ne_binary(), kz_term:ne_binary()) -> kz_json:object().
data(Action, TimeLimit, Format, URL) ->
    kz_json:from_list([{<<"action">>, Action}
                      ,{<<"time_limit">>, TimeLimit}
                      ,{<<"format">>, Format}
                      ,{<<"url">>, URL}
                      ]).

-spec save_record_param(kz_term:ne_binary() | kz_json:object(), kapps_call:call()) ->
    {'ok', kz_json:object() | kz_json:objects()} |
    kz_datamgr:data_error().
save_record_param(Data,Call) ->
    lager:debug(" CircleData : ~p ", [Data]),
    CallId = case source_leg_of_dtmf(Data, Call) of
                 'a' ->
                     lager:debug("circle_cloud leg 'a' "),
                     kapps_call:call_id(Call);
                 'b' ->
                     lager:debug("circle_cloud leg 'b' "),
                     kapps_call:other_leg_call_id(Call)
             end,
    lager:debug("circle_cloud CallId: ~p",[CallId]),
    VObj = kz_json:set_value(<<"record_initiator_id">>, CallId, kz_json:new()),
    VObj1 = kz_json:set_value(<<"record_start_at">>, kz_time:current_unix_tstamp(), VObj),
    KObj = kz_json:set_value(<<"key">>, CallId, kz_json:new()),
    Obj = kz_json:set_value(<<"value">>,  VObj1, KObj),
    Doc = kz_doc:set_id(Obj, CallId),
    lager:debug("circle_cloud doc :~p ", [Doc]),
    kz_datamgr:save_doc(kapps_call:account_db(Call), Doc).

-spec source_leg_of_dtmf(kz_term:ne_binary() | kz_json:object(), kapps_call:call()) -> 'a' | 'b'.
source_leg_of_dtmf(<<_/binary>> = SourceDTMF, Call) ->
    case kapps_call:call_id(Call) =:= SourceDTMF of
        'true' -> 'a';
        'false' -> 'b'
    end;
source_leg_of_dtmf(Data, Call) ->
    source_leg_of_dtmf(kz_json:get_value(<<"dtmf_leg">>, Data), Call).
