# Changing a contract

When you change a contract, the compiler reports the server and client code that no longer matches it. It checks only the code you build together. After a deploy, some clients still run the previous build: a browser tab left open, a cached bundle, or a mobile app that hasn't updated. Those clients use the old contract with the new server.

The same thing happens in reverse if the client is deployed before the server, or if you roll the server back.

## Which changes break old clients

This table describes a client built with the old contract calling a server built with the new one. It applies to codecs made with Sury's default object schemas and with `Codec`'s combinators.

| Change | Result on the old client |
| --- | --- |
| Add a response field | Works. Unknown fields are ignored |
| Remove, rename, or retype a required response field, or start omitting it | `InvalidResponse` |
| Add a value to an enum in a response | `InvalidResponse` for any response that contains the new value |
| Add a declared error | `InvalidResponse` when the server returns that error |
| Add an optional request field | Works |
| Add a required request field | `UnexpectedStatus` with status 400 (`invalid_body`) |
| Remove a request field | Works. The server ignores it |
| Remove an enum value that clients send | `UnexpectedStatus` with status 400 when a client sends it |
| Change the path or method | `UnexpectedStatus`, usually with status 404 |

A response is decoded as a whole. If one account in a list of 50 has an unknown `kind`, the call returns `InvalidResponse` and the client gets none of the list.

## Make a breaking change in steps

**To rename, remove, or retype a field:**

1. Add the new field and keep sending the old one. Deploy the server, then the client that reads the new field.
2. Wait until clients that need the old field are gone.
3. Remove the old field.

**To add a required request field,** add it as an optional field first and choose a default in the handler. Make it required once every client sends it.

**To change a path, a method, or most of an endpoint,** add a second version of it, as described below.

## Version an endpoint

A version is another contract at another path. Register both, and old clients keep calling the one they were built with. You can version one endpoint at a time; the rest of the API doesn't have to change.

Here, version 2 of an endpoint adds a `Loan` kind:

```rescript
// In AccountV1.res
@schema
type kind = | @as("checking") Checking | @as("savings") Savings | @as("other") Other

@schema
type account = {id: string, kind: kind}

let getAccount = Endpoint.get(
  "/api/v1/accounts/:id",
  ~params=SuryCodec.make(paramsSchema),
  ~response=SuryCodec.make(accountSchema),
)
```

```rescript
// In AccountV2.res
@schema
type kind = | @as("checking") Checking | @as("savings") Savings | @as("loan") Loan | @as("other") Other

@schema
type account = {id: string, kind: kind}

let getAccount = Endpoint.get(
  "/api/v2/accounts/:id",
  ~params=SuryCodec.make(paramsSchema),
  ~response=SuryCodec.make(accountSchema),
)
```

On the server, write the logic once with the newest types, and convert its result for version 1:

```rescript
let toV1 = ({id, kind}: AccountV2.account): AccountV1.account => {
  id,
  kind: switch kind {
  | Checking => Checking
  | Savings => Savings
  | Loan | Other => Other
  },
}
```

```rescript
router
->Router.register(
  AccountV1.getAccount->EndpointHandler.make(async (_, {params}) =>
    Ok(toV1(await findAccount(params.id)))
  ),
)
->Router.register(
  AccountV2.getAccount->EndpointHandler.make(async (_, {params}) =>
    Ok(await findAccount(params.id))
  ),
)
```

If you add another kind to version 2, the compiler warns that `toV1` doesn't handle it, so you decide what old clients see.

- **Don't change a version after clients use it,** except in ways the table above lists as working. A new enum value or declared error in version 1 breaks its clients just as it would without versions.
- **Deploy the server first.** Until the server has version 2, calls to it return 404. The same happens if you roll the server back.
- **Check that auth covers both paths.** Middleware registered for `/api/v1/*` doesn't run for `/api/v2/*`. Use a shared prefix, such as `/api/*`, or register it for each version.
- **Log requests to the old version** so you know when you can remove it.

Versions suit clients you can't update, such as mobile apps and other teams' code. For a browser app that you deploy with the server, the steps above and [a prompt to reload](#ask-the-user-to-reload) are usually enough.

## Accept unknown values

If you expect an enum to grow, give the type a case for values it doesn't know. Clients must have this version of the contract before the server sends a new value, so add the case when you first define the enum.

With Sury:

```rescript
type kind = Checking | Savings | Other(string)

let kindSchema = S.union([
  S.literal("checking")->S.shape(_ => Checking),
  S.literal("savings")->S.shape(_ => Savings),
  S.string->S.shape(value => Other(value)),
])

@schema
type account = {id: string, kind: kind}
```

With `Codec`:

```rescript
type kind = Checking | Savings | Other(string)

let kindCodec = Codec.string->Codec.refine(
  value => Ok(
    switch value {
    | "checking" => Checking
    | "savings" => Savings
    | other => Other(other)
    },
  ),
  kind =>
    switch kind {
    | Checking => "checking"
    | Savings => "savings"
    | Other(value) => value
    },
)
```

`"loan"` decodes to `Other("loan")` and encodes back to `"loan"`. Code that switches on `kind` has to handle `Other`, for example by showing a generic label. In both versions the compiler doesn't check that decoding covers every case: a value you add to the type but not to the codec decodes as `Other`.

Use this type only where unknown values are acceptable. In a request body, it makes the server accept any string, so the handler must reject `Other` itself.

## Ask the user to reload

`Client.message` describes `InvalidResponse` as "Something went wrong. Please try again." Trying again doesn't help an outdated client, but loading the new build does. In a browser app, handle `InvalidResponse` before the fallback:

```rescript
let message = error =>
  switch error {
  | Client.InvalidResponse(_) => "This page may be out of date. Reload it and try again."
  | error => Client.message(error, ~declared=_ => "That didn't work.")
  }
```

Show a message or a reload button instead of reloading automatically. A server bug can also cause `InvalidResponse`, and an automatic reload would then repeat forever.
