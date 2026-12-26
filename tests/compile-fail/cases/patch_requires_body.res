// expect: Missing arguments that must be provided: ~body
// A PATCH contract must declare its body codec.
open ResApi
let contract = Endpoint.patch("/accounts/:id", ~params=TestApi.paramsCodec, ~response=TestApi.accountCodec)
