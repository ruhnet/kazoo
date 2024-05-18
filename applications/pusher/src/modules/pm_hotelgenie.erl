%%%-----------------------------------------------------------------------------
%%% @copyright (C) 2023-2026, RuhNet
%%% @doc HotelGenie HTTP Push Module
%%%
%%% Received AMQP Payload JObj from Kamailio:
%%% {[{<<"Account-ID">>,<<"02e0c56bff7a40a1ccf6d959521d6688">>},{<<"To">>,<<"5024">>},{<<"Alert-Key">>,<<"IC_SIL">>},{<<"Alert-Params">>,[<<"5032 - 5032 5032">>]},{<<"App-Name">>,<<"kamailio">>},{<<"App-Version">>,<<"5.5.2">>},{<<"Call-ID">>,<<"48617fa3-55aa-44a0-9465-4606ac0d0c2c">>},{<<"Event-Category">>,<<"notification">>},{<<"Event-Name">>,<<"push_req">>},{<<"Msg-ID">>,<<"1f8a6478-e32e-48a6-b5d1-80416cd4a916">>},{<<"Node">>,<<"kamailio@ke-app1.phonegenie.app">>},{<<"Server-ID">>,<<"kamailio@ke-app1.phonegenie.app-default<83.8790.22>">>},{<<"Sound">>,<<"ring.caf">>},{<<"Token-App">>,<<"io.hotelgenie.app">>},{<<"Token-ID">>,<<"121212">>},{<<"Token-Type">>,<<"hotelgenie">>}, {<<"Payload">>,{[{<<"call-id">>,<<"48617fa3-55aa-44a0-9465-4606ac0d0c2c">>},{<<"caller-id-name">>,<<"5032 5032">>},{<<"caller-id-number">>,<<"5032">>},{<<"proxy">>,<<"sip:10.150.0.2:7000">>},{<<"registration-token">>,<<"f3651786-1a48-454d-a049-f03446ebadc8">>},{<<"utc_unix_timestamp_ms">>,<<"1701647863643">>}]}} ]}
%%% HTTP JSON POST Payload:
%%% {
%%%   "pbxAccountId": "02e0c56bff7a40a1ccf6d959521d6688",
%%%   "extension": "5025",
%%%   "notification": {
%%%     "token": "",
%%%     "title": "Missed call",
%%%     "message": "HotelGenie TEST PUSH notification",
%%%     "metaData": {
%%%         "actionType" : "Call_Request",
%%%         "CallerName" : "Johnny Ritz",
%%%         "CallerID" : "5010",
%%%         "deepLink" : ""
%%%     }
%%%   }
%%% }
%%%
%%% @author Ruel Tmeizeh, RuhNet www.ruhnet.co
%%% @end
%%%-----------------------------------------------------------------------------
-module(pm_hotelgenie).
-behaviour(gen_server).

-include("pusher.hrl").

-define(SERVER, ?MODULE).

-export([start_link/0]).

-export([init/1
        ,handle_call/3
        ,handle_cast/2
        ,handle_info/2
        ,terminate/2
        ,code_change/3
        ]).

-record(state, {tab :: ets:tid()}).
-type state() :: #state{}.

-define(CONNECT_TIMEOUT_MS ,kapps_config:get_integer(?APP_NAME, <<"hotelgenie">>, <<"connect_timeout_ms">>, 10 * ?MILLISECONDS_IN_SECOND) ).
-define(HTTP_OPTS, [{'connect_timeout', ?CONNECT_TIMEOUT_MS}]).

-define(DEFAULT_URL, <<"https://staging.apigenie.app/api/v1/pbxgenie/send-notification">>).
-define(API_AUTH_HEADER, <<"X-API-KEY">>).

-define(HGPUSH_MAP, [{<<"Account-ID">>, [<<"pbxAccountId">>]}
                      ,{<<"To">>, [<<"extension">>]}
                      ,{<<"Call-ID">>, [<<"call-id">>]} % Not required but I think it could be useful in future potentially (troubleshooting)
                      %,{<<"Token-ID">>, [<<"notification">>, <<"token">>]}
                      %,{<<"Action-Type">>, [<<"notification">>, <<"metaData">>, <<"actionType">>]}
                      ,{<<"notification">>, [<<"notification">>]} %this is not on the original AMQP message but is inserted below
                      ]).

-spec start_link() -> kz_types:startlink_ret().
start_link() ->
    gen_server:start_link({'local', ?SERVER}, ?MODULE, [],[]).

-spec init([]) -> {'ok', state()}.
init([]) ->
    kz_util:put_callid(?MODULE),
    lager:notice("pm_hotelgenie: We're starting up, Baby!", []),
    {'ok', #state{tab=ets:new(?MODULE, [])}}.

-spec handle_call(any(), kz_term:pid_ref(), state()) -> kz_types:handle_call_ret_state(state()).
handle_call(_Request, _From, State) ->
    {'reply', {'error', 'not_implemented'}, State}.

% Here is where the incoming push gets handled by the genserver
-spec handle_cast(any(), state()) -> kz_types:handle_cast_ret_state(state()).
handle_cast({'push', JObj}, #state{tab=_ETS}=State) ->
    %TokenApp = kz_json:get_value(<<"Token-App">>, JObj),
    %maybe_send_push_http_request(get_http_client_pid(TokenApp, ETS), JObj),
    maybe_send_push_http_request(JObj),
    {'noreply', State};
handle_cast('stop', State) ->
    {'stop', 'normal', State}.

-spec handle_info(any(), state()) -> kz_types:handle_info_ret_state(state()).
handle_info(_Request, State) ->
    {'noreply', State}.

-spec terminate(any(), state()) -> 'ok'.
terminate(_Reason, #state{tab=ETS}) ->
    ets:delete(ETS),
    'ok'.

-spec code_change(any(), state(), any()) -> {'ok', state()}.
code_change(_OldVsn, State, _Extra) ->
    {'ok', State}.

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%-spec maybe_send_push_http_request(push_app(), kz_json:object()) -> any().
%maybe_send_push_http_request('undefined', _JObj) -> lager:debug("no pid to send HTTP push!");
%maybe_send_push_http_request(Pid, JObj) ->
-spec maybe_send_push_http_request(kz_json:object()) -> any().
maybe_send_push_http_request(JObj) ->
    %MessageJObj = kz_json:from_list([{<<"data">>, build_payload(JObj)}]), %encapsulate payload in {"data":{}}
    TokenID = kz_json:get_value(<<"Token-ID">>, JObj),
    RegToken = kz_json:get_value([<<"Payload">>,<<"registration-token">>], JObj),
    CliNum = kz_json:get_value([<<"Payload">>,<<"caller-id-number">>], JObj),
    CliName = kz_json:get_value([<<"Payload">>,<<"caller-id-name">>], JObj),
    To = kz_json:get_value([<<"To">>], JObj),
    PreObj = kz_json:set_values([
        %{[<<"notification">>, <<"token">>], RegToken}
        {[<<"notification">>, <<"token">>], TokenID}
        ,{[<<"notification">>, <<"title">>], <<"Incoming call">>}
        ,{[<<"notification">>, <<"message">>], <<"HotelGenie Push Message">>}
        ,{[<<"notification">>, <<"metaData">>, <<"actionType">>], <<"Call_Request">>}
        ,{[<<"notification">>, <<"metaData">>, <<"CallerID">>], CliNum}
        ,{[<<"notification">>, <<"metaData">>, <<"CallerName">>], CliName}
      ], JObj),
    MessageJObj = build_payload(PreObj),
    %io:fwrite("pm_hotelgenie: PreObj:\n\n~p\n\n", [PreObj]),
    %X = kz_json:from_list([{<<"something">>, <<"else">>},{<<"and">>,<<"again">>},{<<"barf">>, <<"duh">>}]),
    %io:fwrite("pm_hotelgenie: X:\n ~p \n", [X]),
    %XMap = kz_json:to_map(X),
    %io:fwrite("pm_hotelgenie: XMap:\n ~p \n", [XMap]),
    %Message = kz_maps:merge(kz_json:to_map(MessageJObj), Envelope),
    %XJson = kz_json:encode(XMap, ['pretty']),
    Message = kz_json:to_map(MessageJObj),
    %http_client:send_req(Pid, [TokenID], Message).
    lager:info("pushing to HTTP for call from '~s' to '~s' with TokenID '~s' and registration token: '~s'", [CliNum, To, TokenID, RegToken]),
    push_http(TokenID, Message).

-spec push_http(term(), kz_json:object()) -> any().
push_http(TokenID, JObj) ->
    Body = kz_json:encode(JObj, ['pretty']),
    Url = kapps_config:get_ne_binary(?CONFIG_CAT, [<<"hotelgenie">>, <<"host">>], ?DEFAULT_URL),
    Secret = kapps_config:get_binary(?CONFIG_CAT, [<<"hotelgenie">>, <<"api_key">>], 'undefined'),
    lager:debug("Sending HTTP push to URL: '~s' Body: ~s", [Url, Body]),
    Headers = [ {"Content-Type", "application/json"}, {?API_AUTH_HEADER, Secret} ],
    Fired = kz_http:req('post', Url, Headers, Body, ?HTTP_OPTS),
    handle_resp(TokenID, JObj, Fired).

-spec handle_resp(kz_term:ne_binary(), kz_json:object(), kz_http:ret()) -> 'ok'.
handle_resp(TokenID, _JObj, {'ok', RespCode, _, RespBody})
    when RespCode >= 200
         andalso RespCode =< 202 ->
    lager:debug("Sent HTTP push ~s successfully with ~p received. Response body: ~s", [TokenID, RespCode, RespBody]);
handle_resp(TokenID, _JObj, {'ok', RespCode, _, _} = Resp) ->
    lager:info("Non-200/201 response code: ~p on push token ~s Response: ~p" ,[RespCode, TokenID, Resp]);
handle_resp(TokenID, _JObj, {'error', E}) ->
    lager:notice("Failed (error) to fire push HTTP ~s Error: ~s", [TokenID, E]).

-spec build_payload(kz_json:object()) -> kz_json:object().
build_payload(JObj) ->
    kz_json:foldl(fun map_key/3, kz_json:new(), JObj).

-spec map_key(term(), term(), kz_json:object()) -> kz_json:object().
map_key(K, V, JObj) ->
    case lists:keyfind(K, 1, ?HGPUSH_MAP) of
        'false' -> JObj;
        {_, Fun} when is_function(Fun, 2) -> Fun(V, JObj);
        {_, K1} -> kz_json:set_value(K1, V, JObj)
    end.
