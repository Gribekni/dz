#!/bin/bash

set -e

# ====== ПАРСИНГ АРГУМЕНТОВ ======

for arg in "$@"; do
  case $arg in
    --app=*)
      APP_NAME="${arg#*=}"
      ;;
    --version=*)
      VERSION="${arg#*=}"
      ;;
    --env=*)
      ENVIRONMENT="${arg#*=}"
      ;;
    *)
      echo "Unknown parameter: $arg"
      exit 1
      ;;
  esac
done

if [[ -z "$APP_NAME" || -z "$VERSION" || -z "$ENVIRONMENT" ]]; then
  echo "Usage: ./deploy.sh --app=myapp --version=1.2.3 --env=production"
  exit 1
fi

echo "Deploying $APP_NAME version $VERSION to $ENVIRONMENT"

APP_DIR="/var/www/$APP_NAME"
BACKUP_DIR="/var/backups/$APP_NAME"
REPO_URL="https://github.com/yourrepo/$APP_NAME.git"

# ====== ПРОВЕРКА ЗАВИСИМОСТЕЙ ======

for cmd in git docker nginx curl; do
  if ! command -v $cmd &> /dev/null; then
    echo "Error: $cmd is not installed"
    exit 1
  fi
done

echo "All dependencies OK"

# ====== КЛОНИРОВАНИЕ / ОБНОВЛЕНИЕ ======

if [ ! -d "$APP_DIR" ]; then
  git clone $REPO_URL $APP_DIR
else
  cd $APP_DIR
  git fetch --all
fi

cd $APP_DIR
git checkout $VERSION

# ====== БЭКАП ======

mkdir -p $BACKUP_DIR
TIMESTAMP=$(date +%Y%m%d%H%M%S)

if [ -d "$APP_DIR/current" ]; then
  cp -r "$APP_DIR/current" "$BACKUP_DIR/backup_$TIMESTAMP"
  echo "Backup created"
fi

# ====== ДЕПЛОЙ (через docker) ======

echo "Building docker image..."
docker build -t $APP_NAME:$VERSION .

echo "Stopping old container..."
docker rm -f $APP_NAME 2>/dev/null || true

echo "Starting new container..."
docker run -d \
  --name $APP_NAME \
  -p 8080:8080 \
  $APP_NAME:$VERSION

# ====== HEALTH CHECK ======

sleep 5

if curl -f http://localhost:8080/health; then
  echo "Deployment successful"
else
  echo "Health check failed. Rolling back..."

  docker rm -f $APP_NAME

  LAST_BACKUP=$(ls -t $BACKUP_DIR | head -n1)
  cp -r "$BACKUP_DIR/$LAST_BACKUP" "$APP_DIR/current"

  docker build -t $APP_NAME:rollback .
  docker run -d --name $APP_NAME -p 8080:8080 $APP_NAME:rollback

  echo "Rollback completed"
  exit 1
fi

echo "Deploy finished successfully"
