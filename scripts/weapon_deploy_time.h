/* weapon_deploy_time.h
	provides: Weapon1DeployFrames, limited to weapon 1's deploy_time customParam.
	Create() should set Weapon1DeployFrames to the animator's frame count for the base deploy animations (whatever looks good).
	The animations then scale their speeds to that value, whether the base value or the custom one.
	provides: GetFramesUntilDeployedWeapon1, which interceptors use to gate their launches.
	Declare isOpen and wantOpen before this header, call SetDeployFrame() when starting to open and SetRetractFrame() when starting to close.
	Create() should also set retractFrame = (get GAME_FRAME) - Weapon1DeployFrames, so a unit that never opened reports its full deploy time.
*/

static-var Weapon1DeployFrames;
static-var deployFrame, retractFrame, framesUntilDeployed;

#ifndef FRAMES_TO_REDEPLOY
	#define FRAMES_TO_REDEPLOY(retractedFrames) (retractedFrames)
#endif

SetDeployTimeWeapon1(frames)
{
	Weapon1DeployFrames = frames;
}

UpdateFramesUntilDeployed()
{
	if (isOpen)
	{
		framesUntilDeployed = 0;
	}
	else if (wantOpen)
	{
		framesUntilDeployed = deployFrame - (get GAME_FRAME);
		if (framesUntilDeployed < 0)
		{
			framesUntilDeployed = 0;
		}
	}
	else
	{
		framesUntilDeployed = deployFrame - retractFrame;
		if (framesUntilDeployed < 0)
		{
			framesUntilDeployed = 0;
		}
		framesUntilDeployed = framesUntilDeployed + FRAMES_TO_REDEPLOY((get GAME_FRAME) - retractFrame);
		if (framesUntilDeployed > Weapon1DeployFrames)
		{
			framesUntilDeployed = Weapon1DeployFrames;
		}
	}
}

SetDeployFrame()
{
	call-script UpdateFramesUntilDeployed();
	deployFrame = (get GAME_FRAME) + framesUntilDeployed;
}

SetRetractFrame()
{
	retractFrame = get GAME_FRAME;
}

GetFramesUntilDeployedWeapon1(frames)
{
	call-script UpdateFramesUntilDeployed();
	frames = framesUntilDeployed;
}
