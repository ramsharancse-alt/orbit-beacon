pipeline {
  agent any

  // L2.1: Trigger automatically from GitHub push webhook (/github-webhook/)
  triggers {
    githubPush()
  }

  // L2.10: Pipeline hygiene (timestamps, timeout, no concurrent deploys, log retention)
  options {
    timestamps()
    timeout(time: 20, unit: 'MINUTES')
    disableConcurrentBuilds()
    buildDiscarder(logRotator(numToKeepStr: '10'))
  }

  // Configurable via Jenkins global/folder environment variables without editing this file
  environment {
    REGISTRY_NAMESPACE = "${env.REGISTRY_NAMESPACE ?: 'ghcr.io/ramsharancse-alt'}"
    REGISTRY           = "${env.REGISTRY ?: ''}"
    GITHUB_USER        = "${env.GITHUB_USER ?: 'ramsharancse-alt'}"
    APP_DIR            = "${env.APP_DIR ?: '/opt/orbit-beacon'}"
    GITLEAKS_IMAGE     = 'zricethezav/gitleaks:v8.21.2'
    TRIVY_IMAGE        = 'aquasec/trivy:0.58.1'
  }

  stages {
    stage('Checkout & Metadata') {
      steps {
        checkout scm
        script {
          env.GIT_SHA = sh(script: 'git rev-parse --short HEAD', returnStdout: true).trim()
          env.BUILD_TIME = sh(script: 'date -u +%Y-%m-%dT%H:%M:%SZ', returnStdout: true).trim()
          env.REGISTRY_HOST = env.REGISTRY?.trim() ? env.REGISTRY.trim() : env.REGISTRY_NAMESPACE.tokenize('/').first()
        }
        sh '''#!/usr/bin/env bash
          set -euo pipefail
          echo "Commit SHA : ${GIT_SHA}"
          echo "Build Time : ${BUILD_TIME}"
          echo "Registry   : ${REGISTRY_NAMESPACE} (host: ${REGISTRY_HOST})"
        '''
      }
    }

    // L2.2: Lint and unit tests across all three services
    stage('Lint & Test') {
      steps {
        sh '''#!/usr/bin/env bash
          set -euo pipefail
          for svc in api worker frontend; do
            echo "=== Lint & Test: services/${svc} ==="
            if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then
              (
                cd "services/${svc}"
                npm ci
                npm run lint
                npm test
              )
            else
              docker run --rm \
                -v "${PWD}:/work" \
                -w "/work/services/${svc}" \
                node:24.22.3-alpine \
                sh -c "npm ci && npm run lint && npm test"
            fi
          done
        '''
      }
    }

    // L2.3: Secret scan of the checked-out repository working tree
    // Uses --no-git so the gate blocks any secret present in the built tree without
    // tripping on the pre-L0 starter commit history (which already removed .env.production).
    stage('Secret Scan (Gitleaks)') {
      steps {
        sh '''#!/usr/bin/env bash
          set -euo pipefail
          if command -v gitleaks >/dev/null 2>&1; then
            gitleaks detect --source . --no-git --redact --verbose
          else
            docker run --rm \
              -v "${PWD}:/repo:ro" \
              "${GITLEAKS_IMAGE}" \
              detect --source /repo --no-git --redact --verbose
          fi
        '''
      }
    }

    // L2.4: Build SHA-tagged Docker images with build metadata injected into API
    stage('Build Images') {
      steps {
        sh '''#!/usr/bin/env bash
          set -euo pipefail
          docker build \
            --build-arg GIT_SHA="${GIT_SHA}" \
            --build-arg BUILD_TIME="${BUILD_TIME}" \
            --build-arg GITHUB_USER="${GITHUB_USER}" \
            -t "${REGISTRY_NAMESPACE}/orbit-beacon-api:${GIT_SHA}" \
            ./services/api

          docker build \
            -t "${REGISTRY_NAMESPACE}/orbit-beacon-worker:${GIT_SHA}" \
            ./services/worker

          docker build \
            -t "${REGISTRY_NAMESPACE}/orbit-beacon-frontend:${GIT_SHA}" \
            ./services/frontend
        '''
      }
    }

    // L2.5: Container vulnerability scan — fails the build on any HIGH or CRITICAL CVE
    // Uses native `trivy` if installed on the Jenkins agent, otherwise runs the official Trivy container.
    stage('Image Scan (Trivy)') {
      steps {
        sh '''#!/usr/bin/env bash
          set -euo pipefail
          for svc in api worker frontend; do
            IMAGE="${REGISTRY_NAMESPACE}/orbit-beacon-${svc}:${GIT_SHA}"
            echo "=== Trivy scan: ${IMAGE} ==="
            if command -v trivy >/dev/null 2>&1; then
              trivy image --severity HIGH,CRITICAL --exit-code 1 --no-progress "${IMAGE}"
            else
              docker run --rm \
                -v /var/run/docker.sock:/var/run/docker.sock \
                -v trivy-cache:/root/.cache/ \
                "${TRIVY_IMAGE}" \
                image --severity HIGH,CRITICAL --exit-code 1 --no-progress "${IMAGE}"
            fi
          done
        '''
      }
    }

    // L2.6 & L2.9: Push verified SHA-tagged images using Jenkins credentials
    stage('Push to Registry') {
      steps {
        withCredentials([
          usernamePassword(
            credentialsId: 'registry-creds',
            usernameVariable: 'REG_USER',
            passwordVariable: 'REG_PASS'
          )
        ]) {
          sh '''#!/usr/bin/env bash
            set -euo pipefail
            printf '%s\n' "${REG_PASS}" | docker login "${REGISTRY_HOST}" -u "${REG_USER}" --password-stdin
            for svc in api worker frontend; do
              docker push "${REGISTRY_NAMESPACE}/orbit-beacon-${svc}:${GIT_SHA}"
            done
          '''
        }
      }
    }

    // L2.7, L2.8 & L2.9: Deploy to VM over SSH, run smoke tests, auto-rollback on failure
    stage('Deploy & Smoke Test') {
      steps {
        sshagent(credentials: ['deploy-ssh-key']) {
          withCredentials([
            string(credentialsId: 'deploy-host', variable: 'DEPLOY_HOST'),
            string(credentialsId: 'deploy-user', variable: 'DEPLOY_USER'),
            usernamePassword(
              credentialsId: 'registry-creds',
              usernameVariable: 'REG_USER',
              passwordVariable: 'REG_PASS'
            )
          ]) {
            sh '''#!/usr/bin/env bash
              set -euo pipefail
              SSH_OPTS="-o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=15"
              REMOTE="${DEPLOY_USER}@${DEPLOY_HOST}"

              ssh ${SSH_OPTS} "${REMOTE}" "mkdir -p '${APP_DIR}/scripts'"
              scp ${SSH_OPTS} docker-compose.prod.yml "${REMOTE}:${APP_DIR}/docker-compose.prod.yml"
              scp ${SSH_OPTS} scripts/deploy.sh "${REMOTE}:${APP_DIR}/scripts/deploy.sh"
              ssh ${SSH_OPTS} "${REMOTE}" "chmod +x '${APP_DIR}/scripts/deploy.sh'"

              # Authenticate to registry on the VM without exposing the token in process args
              printf '%s\n' "${REG_PASS}" | ssh ${SSH_OPTS} "${REMOTE}" \
                "docker login '${REGISTRY_HOST}' -u '${REG_USER}' --password-stdin"

              # Deploy, wait for healthchecks, smoke-test /api/health, /api/orders, /api/version,
              # and automatically roll back to .last_good_tag on failure
              DEPLOY_RC=0
              ssh ${SSH_OPTS} "${REMOTE}" \
                "cd '${APP_DIR}' && ./scripts/deploy.sh '${GIT_SHA}' '${REGISTRY_NAMESPACE}'" || DEPLOY_RC=$?

              # Always log out of the registry on the target VM
              ssh ${SSH_OPTS} "${REMOTE}" "docker logout '${REGISTRY_HOST}' >/dev/null 2>&1 || true"

              exit "${DEPLOY_RC}"
            '''
          }
        }
      }
    }
  }

  // L2.10: Post-build cleanup and registry logout
  post {
    always {
      sh '''#!/usr/bin/env bash
        docker logout "${REGISTRY_HOST:-ghcr.io}" >/dev/null 2>&1 || true
        if [ -n "${GIT_SHA:-}" ]; then
          for svc in api worker frontend; do
            docker rmi "${REGISTRY_NAMESPACE}/orbit-beacon-${svc}:${GIT_SHA}" >/dev/null 2>&1 || true
          done
        fi
      '''
      cleanWs()
    }
    success {
      echo "Pipeline succeeded: deployed commit ${env.GIT_SHA} (${env.BUILD_TIME})."
    }
    failure {
      echo "Pipeline failed for commit ${env.GIT_SHA ?: 'unknown'}. If failure occurred during deploy/smoke test, automatic rollback was triggered on the VM."
    }
  }
}
