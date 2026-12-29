from fastapi import APIRouter

from app.api.v1 import auth, companion, health, profile, study_notes, sync

router = APIRouter(prefix="/api/v1")
router.include_router(health.router, tags=["Operations"])

router.include_router(auth.router)
router.include_router(companion.router)
router.include_router(profile.router)

router.include_router(sync.router)
router.include_router(study_notes.router)
