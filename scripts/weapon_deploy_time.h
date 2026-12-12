/* weapon_deploy_time.h
	provides: Weapon1DeployFrames, limited to weapon 1's deploy_time customParam.
	Create() should set Weapon1DeployFrames to the animator's frame count for the base deploy animations (whatever looks good).
	The animations then scale their speeds to that value, whether the base value or the custom one.
*/

static-var Weapon1DeployFrames;

SetDeployTimeWeapon1(frames)
{
	Weapon1DeployFrames = frames;
}
