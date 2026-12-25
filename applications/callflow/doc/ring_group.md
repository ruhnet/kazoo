## Ring Group

### About Ring Group

Ring group callflow element allows calling multiple endpoints with given strategy and timeout.

#### Schema

Validator for the Ring Group callflow element



Key | Description | Type | Default | Required | Support Level
--- | ----------- | ---- | ------- | -------- | -------------
`endpoints.[].delay` | How long to delay ringing the endpoint, in seconds | `integer()` | `0` | `false` |  
`endpoints.[].endpoint_type` | The type (device, user, etc) of endpoint | `string('device' | 'user' | 'group')` |   | `true` |  
`endpoints.[].id` | The ID of the endpoint | `string(1..128)` |   | `true` |  
`endpoints.[].reject_scope_id` | An explicit reject scope to apply to the endpoint, overriding the default (user ID) | `string(1..128)` |   | `false` |  
`endpoints.[].timeout` | How long to ring the endpoint, in seconds | `integer()` | `20` | `false` |  
`endpoints.[].weight` | Weight of endpoint, different usage in various strategies | `integer()` |   | `false` |  
`endpoints` | Endpoint IDs (devices, users, etc) included in the ring group | `array(object())` |   | `true` |  
`fail_on_single_reject` | If any leg rejects the call, cancel all other legs | `boolean()` |   | `false` |  
`ignore_forward` | If true, will ignore SIP redirect requests for call-forwarded devices | `boolean()` | `true` | `false` |  
`reject_scope` | Which legs a rejected leg cancels. `group`: use `fail_on_single_reject` for any endpoint in the whole ring group. `member`: only the other legs of the same ring group user (or group). `member` requires the `simultaneous` strategy and requires `CHANNEL_HANGUP` in ecallmgr's `fs_additional_events` | `string('group' | 'member')` | `group` | `false` |  
`repeats` | How many times to retry the ring group | `integer()` | `1` | `false` |  
`ringback` | Ringback to use | `string()` |   | `false` |  
`ringtones.external` | Ring tone for calls from external sources | `string()` |   | `false` |  
`ringtones.internal` | Ring tone for calls from external sources | `string()` |   | `false` |  
`ringtones` |   | `object()` |   | `false` |  
`skip_module` | When set to true this callflow action is skipped, advancing to the wildcard branch (if any) | `boolean()` |   | `false` |  
`strategy` | How to ring the members of the group | `string('simultaneous' | 'single' | 'weighted_random')` | `simultaneous` | `false` |  
`timeout` | How long to ring the ring group before continuing, in seconds | `integer()` | `20` | `false` |  






#### Strategy

There are three strategies that can be chosen:

* `single` - ring one endpoint after another
* `simultaneous` - ring all endpoints at the same time (default)
* `weighted_random` - randomize the list of endpoints, then use `single` strategy

#### Reject scope

By default, `fail_on_single_reject` applies to the whole ring group: one endpoint rejection stops every leg.

With `"reject_scope": "member"`, an endpoint rejection only stops the other legs of the same entry in `endpoints`. When a user declines on one device, the user's other devices stop ringing and the other members keep ringing.

* The causes which count as a reject are `CALL_REJECTED` (SIP 401, 402, 403, 407, 603 and 608), or the comma separated list in `fail_on_single_reject`, e.g. `"CALL_REJECTED,USER_BUSY"` for phones which decline with a 486.
* A `device` entry is a member of its own, even if its owner is also in the ring group.
* The members of a `group` endpoint entry each have their own scope.
* A call forwarded leg is stopped along with the member's devices, but a reject from it does not stop them.
* The `simultaneous` strategy is required for reject scope to work.
* The `"reject_scope_id"` key on endpoints can be use to create arbitrary reject groups instead of using the default, which is to group by user when a user ID is given as the endpoint.

Ecallmgr must receive the FreeSWITCH `CHANNEL_HANGUP` event to act on reject scope. `CHANNEL_HANGUP` isn't a default event, so it must be added to `fs_additional_events` in the `ecallmgr` system config.

#### Endpoints

Endpoints can be:
* `device` - a single device will be added to the `ring group`
* `user` - all devices of the user will be added to the `ring group`
* `group` - all devices of a [group](https://docs.2600hz.com/dev/applications/crossbar/doc/groups/) will be added to the `ring group`

Once all the endpoints have been resolved, the `strategy` will be applied to the resulting list of devices and the ring group will be executed.
