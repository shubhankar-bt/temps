# Windows CMD alternative

If you are in PuTTY on Linux, use [guide.md](guide.md). These notes are for an actual Windows Command Prompt only. This release uses authenticated plaintext Redis and Sentinel in every region. Review [access controls and rollback](OPERATIONS.md) first.

1. Use a separate private copy. Open CMD in the Redis-CMD directory. Run `kubectl version --client`. Edit config\UAT.cmd with absolute CFG and KEYDIR paths, CTX, API, NS and NSUID. Verify the API and namespace UID independently. Set TLS=off. Do not put secrets or filled-in settings in Git.
2. Only for the CMD launcher, replace both image placeholders in redis-ha.yaml with the approved digest-pinned reference. Replace replace-me-storage-class in that file and ha.cmd with the approved storage class. Keep shell scripts in LF format.
3. Prepare admin.txt and app.txt in KEYDIR as separate 64-character lowercase hex passwords with no newlines. No certificates are required.
4. Run each command individually. Confirm the region when prompted. Stop on any error.

~~~bat
ha.cmd UAT check
ha.cmd UAT install
ha.cmd UAT pods
ha.cmd UAT verify
~~~

5. Expect three 0/2 Running pods and three Bound volumes. Prepare the application changes in step 5 of the [Linux guide](guide.md). Do not switch traffic. During the maintenance window pause writes, verify the source and create a fresh snapshot using the same checks as step 6. Here is the Windows CMD equivalent with the supplied source container name. Change the source pod and use an empty encrypted backup folder.

~~~bat
call config\UAT.cmd
set "K=kubectl --kubeconfig "%CFG%" --context "%CTX%" -n %NS%"
set "SOURCEPOD=YOUR_VERIFIED_STANDALONE_POD"
%K% get endpointslices -l kubernetes.io/service-name=redis-service -o wide
%K% exec %SOURCEPOD% -c redis-container -- redis-cli INFO keyspace
%K% exec %SOURCEPOD% -c redis-container -- redis-cli LASTSAVE
%K% exec %SOURCEPOD% -c redis-container -- redis-cli BGSAVE
~~~

Wait for the save to complete. Require a newer LASTSAVE and successful persistence before copying.

~~~bat
%K% exec %SOURCEPOD% -c redis-container -- redis-cli LASTSAVE
%K% exec %SOURCEPOD% -c redis-container -- redis-cli INFO persistence
pushd "E:\RestrictedBackup"
%K% cp %SOURCEPOD%:/data/dump.rdb frozen.rdb -c redis-container
%K% cp frozen.rdb fc-ha-0:/data/dump.rdb -c redis --no-preserve
popd
ha.cmd UAT restore
~~~

6. Confirm Seed ready, reconcile counts and only then run `ha.cmd UAT start` and `ha.cmd UAT status`. Finish the application cutover and validation in step 7 of the guide. Repeat with separate credentials, copies and verified targets for PROD. Demo and switch remain DEV-only.
